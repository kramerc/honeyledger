class Simplefin::ImportTransactionsJob < ApplicationJob
  queue_as :default

  # Runs after the refresh that enqueued it has already reloaded the user's
  # pages, so reload them again for the balances and rows booked here.
  after_perform do |job|
    Simplefin::Account.find_by(id: job.arguments.first[:simplefin_account_id])&.connection&.broadcast_connections_refresh
  end

  def perform(simplefin_account_id:)
    return unless AccountSource.exists?(sourceable_type: "Simplefin::Account", sourceable_id: simplefin_account_id)

    transactions = Simplefin::Transaction
      .where(account_id: simplefin_account_id)
      .includes(account: { connection: :user })
      .left_joins(:ledger_transactions)
      .where("transactions.id IS NULL OR (transactions.merged_into_id IS NULL AND transactions.excluded_at IS NULL AND simplefin_transactions.synced_at > COALESCE(transactions.synced_at, '1970-01-01'))")

    Transaction.collecting_sidebar_broadcasts do
      transactions.find_each do |simplefin_transaction|
        user = simplefin_transaction.account.connection.user
        ledger_account = simplefin_transaction.account.ledger_accounts.first
        next if ledger_account.nil?

        # Direction is decided once per row and drives reconciliation, kind, and
        # src/dest assignment below. Normally the sign decides it: a negative amount
        # is a charge (ledger account on src), non-negative is a refund/credit
        # (ledger on dest). One feed signs both legs of an internal transfer
        # negative, so an inbound transfer is flipped by description (#222) — only
        # the direction is overridden, the amount is stored as .abs either way and
        # Simplefin::Transaction stays a verbatim mirror. The rule lives on the row
        # model so the opening-balance walk-back reads the same answer (#227).
        direction = simplefin_transaction.ledger_direction
        ledger_side = direction.ledger_side

        existing_source = TransactionSource.find_by(sourceable: simplefin_transaction)

        if existing_source
          ledger_transaction = existing_source.ledger_transaction
          canonical_source = ledger_transaction.transaction_sources.order(:created_at, :id).first

          # Re-sync only when this source is the first writer of the ledger transaction.
          # A secondary source never overwrites canonical fields; it only stamps
          # synced_at so the outer query stops re-matching this row.
          unless canonical_source.id == existing_source.id
            ledger_transaction.mark_synced_by_secondary_source!(canonical_source, simplefin_transaction)
            next
          end

          # Refresh source-driven scalars only. Counterpart account, description,
          # and merge/exclude state were settled at first import (possibly adjusted
          # by AutoMerge or by the user) and must not be re-derived on every resync —
          # re-running counterpart creation here is what produced #137.
          ledger_transaction.update!(
            amount_minor: simplefin_transaction.amount_minor.abs,
            transacted_at: simplefin_transaction.transacted_at || simplefin_transaction.posted || Time.current,
            cleared_at: simplefin_transaction.posted,
            # The version of the source this transaction now reflects. Using the row's
            # own synced_at instead of the clock keeps a change a refresh saves during
            # this import ahead of the stamp, so the next import still picks it up.
            synced_at: simplefin_transaction.synced_at || Time.current
          )
          next
        elsif (match = Transaction::Reconcile.call(
          ledger_account: ledger_account,
          amount_minor: simplefin_transaction.amount_minor.abs,
          currency_id: ledger_account.currency_id,
          transacted_at: simplefin_transaction.transacted_at || simplefin_transaction.posted || Time.current,
          description: simplefin_transaction.description,
          ledger_side: ledger_side,
          incoming_source: simplefin_transaction
        ))
          # Same concurrent-attach guard as the new-creation branch below — if a
          # parallel job attaches this source between Reconcile returning and our
          # insert, the AR transaction rolls back and we move on.
          begin
            Transaction.transaction do
              canonical_source = match.transaction_sources.order(:created_at, :id).first
              TransactionSource::Attach.call(
                transaction: match, sourceable: simplefin_transaction,
                direction_overridden: direction.direction_overridden?
              )
              match.mark_synced_by_secondary_source!(canonical_source, simplefin_transaction)
            end
          rescue TransactionSource::Attach::MismatchedTransaction
            # Another import handled this source; skip this iteration.
          end
          next
        else
          transaction = Transaction.new
        end

        rule = user.import_rules.for_description(simplefin_transaction.description).first
        rule_account = rule&.account
        bs_rule_account = rule_account if rule_account&.balance_sheet?

        kind = ledger_side == :src ? :expense : :revenue
        counterpart = if rule_account && !bs_rule_account
          rule_account
        else
          Account.find_or_create_for_import(user: user, description: simplefin_transaction.description, kind: kind, currency: ledger_account.currency, skip_rules: true)
        end

        if ledger_side == :src
          transaction_src = ledger_account
          transaction_dest = counterpart
        else
          transaction_src = counterpart
          transaction_dest = ledger_account
        end

        transaction.user = user
        transaction.src_account = transaction_src
        transaction.dest_account = transaction_dest
        transaction.description = simplefin_transaction.description
        transaction.amount_minor = simplefin_transaction.amount_minor.abs
        transaction.currency = ledger_account.currency
        transaction.transacted_at = simplefin_transaction.transacted_at || simplefin_transaction.posted || Time.current
        transaction.cleared_at = simplefin_transaction.posted
        transaction.synced_at = simplefin_transaction.synced_at || Time.current
        # Wrap save+attach so a concurrent import that creates the source row
        # first rolls back this iteration cleanly instead of leaving an
        # orphaned ledger transaction with no source.
        begin
          Transaction.transaction do
            transaction.save!
            TransactionSource::Attach.call(
              transaction: transaction, sourceable: simplefin_transaction,
              direction_overridden: direction.direction_overridden?
            )
          end
        rescue TransactionSource::Attach::MismatchedTransaction
          next
        end

        if rule&.exclude?
          Transaction::Exclude.new(transaction, user: user).call
        else
          Transaction::AutoMerge.call(transaction, rule_account: bs_rule_account)
        end
      end
    end
  end
end
