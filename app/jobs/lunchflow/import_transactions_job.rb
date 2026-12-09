class Lunchflow::ImportTransactionsJob < ApplicationJob
  queue_as :default

  # Runs after the refresh that enqueued it has already reloaded the user's
  # pages, so reload them again for the balances and rows booked here.
  after_perform do |job|
    Lunchflow::Account.find_by(id: job.arguments.first[:lunchflow_account_id])&.connection&.broadcast_connections_refresh
  end

  def perform(lunchflow_account_id:)
    return unless AccountSource.exists?(sourceable_type: "Lunchflow::Account", sourceable_id: lunchflow_account_id)

    transactions = Lunchflow::Transaction
      .where(account_id: lunchflow_account_id)
      .includes(account: { connection: :user })
      .left_joins(:ledger_transactions)
      .where("transactions.id IS NULL OR (transactions.merged_into_id IS NULL AND transactions.excluded_at IS NULL AND lunchflow_transactions.synced_at > COALESCE(transactions.synced_at, '1970-01-01'))")

    Transaction.collecting_sidebar_broadcasts do
      transactions.find_each do |lunchflow_transaction|
        user = lunchflow_transaction.account.connection.user
        ledger_account = lunchflow_transaction.account.ledger_accounts.first
        next if ledger_account.nil?

        description = lunchflow_transaction.resolved_description

        # Direction is decided once per row and drives reconciliation, kind, and
        # src/dest assignment below. Normally the sign decides it: a negative amount
        # is a charge (ledger account on src), non-negative is a refund/credit
        # (ledger on dest). A feed that signs both legs of an internal transfer
        # negative has its inbound leg flipped by description (#222) — only the
        # direction is overridden, the amount is stored as .abs either way and
        # Lunchflow::Transaction stays a verbatim mirror. This feed signs those rows
        # correctly today, so the negative? gate leaves it inert. The rule lives on
        # the row model so the opening-balance walk-back reads the same answer (#227).
        direction = lunchflow_transaction.ledger_direction
        ledger_side = direction.ledger_side

        existing_source = TransactionSource.find_by(sourceable: lunchflow_transaction)

        if existing_source
          ledger_transaction = existing_source.ledger_transaction
          canonical_source = ledger_transaction.transaction_sources.order(:created_at, :id).first

          # Re-sync only when this source is the first writer of the ledger transaction.
          # A secondary source never overwrites canonical fields; it only stamps
          # synced_at so the outer query stops re-matching this row.
          unless canonical_source.id == existing_source.id
            ledger_transaction.mark_synced_by_secondary_source!(canonical_source, lunchflow_transaction)
            next
          end

          # Refresh source-driven scalars only. Counterpart account, description,
          # and merge/exclude state were settled at first import (possibly adjusted
          # by AutoMerge or by the user) and must not be re-derived on every resync —
          # re-running counterpart creation here is what produced #137.
          ledger_transaction.update!(
            amount_minor: lunchflow_transaction.amount_minor.abs,
            transacted_at: lunchflow_transaction.date || Time.current,
            cleared_at: lunchflow_transaction.pending ? nil : lunchflow_transaction.date,
            # The version of the source this transaction now reflects. Using the row's
            # own synced_at instead of the clock keeps a change a refresh saves during
            # this import ahead of the stamp, so the next import still picks it up.
            synced_at: lunchflow_transaction.synced_at || Time.current
          )
          next
        elsif (match = Transaction::Reconcile.call(
          ledger_account: ledger_account,
          amount_minor: lunchflow_transaction.amount_minor.abs,
          currency_id: ledger_account.currency_id,
          transacted_at: lunchflow_transaction.date || Time.current,
          description: description,
          ledger_side: ledger_side,
          incoming_source: lunchflow_transaction
        ))
          # Same concurrent-attach guard as the new-creation branch below — if a
          # parallel job attaches this source between Reconcile returning and our
          # insert, the AR transaction rolls back and we move on.
          begin
            Transaction.transaction do
              canonical_source = match.transaction_sources.order(:created_at, :id).first
              TransactionSource::Attach.call(
                transaction: match, sourceable: lunchflow_transaction,
                direction_overridden: direction.direction_overridden?
              )
              match.mark_synced_by_secondary_source!(canonical_source, lunchflow_transaction)
            end
          rescue TransactionSource::Attach::MismatchedTransaction
            # Another import handled this source; skip this iteration.
          end
          next
        else
          transaction = Transaction.new
        end

        rule = user.import_rules.for_description(description).first
        rule_account = rule&.account
        bs_rule_account = rule_account if rule_account&.balance_sheet?

        kind = ledger_side == :src ? :expense : :revenue
        counterpart = if rule_account && !bs_rule_account
          rule_account
        else
          Account.find_or_create_for_import(user: user, description: description, kind: kind, currency: ledger_account.currency, skip_rules: true)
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
        transaction.description = description
        transaction.amount_minor = lunchflow_transaction.amount_minor.abs
        transaction.currency = ledger_account.currency
        transaction.transacted_at = lunchflow_transaction.date || Time.current
        transaction.cleared_at = lunchflow_transaction.pending ? nil : lunchflow_transaction.date
        transaction.synced_at = lunchflow_transaction.synced_at || Time.current
        # Wrap save+attach so a concurrent import that creates the source row
        # first rolls back this iteration cleanly instead of leaving an
        # orphaned ledger transaction with no source.
        begin
          Transaction.transaction do
            transaction.save!
            TransactionSource::Attach.call(
              transaction: transaction, sourceable: lunchflow_transaction,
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
