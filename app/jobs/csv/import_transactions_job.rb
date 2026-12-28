class Csv::ImportTransactionsJob < ApplicationJob
  queue_as :default

  def perform(import_id)
    import = Csv::Import.find_by(id: import_id)
    return if import.nil?

    csv_transactions = Csv::Transaction
      .where(import_id: import.id)
      .includes(import: [ :user, { account: :currency } ])
      .left_joins(:ledger_transactions)
      .where("transactions.id IS NULL OR (transactions.merged_into_id IS NULL AND transactions.excluded_at IS NULL AND csv_transactions.synced_at > COALESCE(transactions.synced_at, '1970-01-01'))")

    Transaction.collecting_sidebar_broadcasts do
      csv_transactions.find_each do |csv_transaction|
        user = csv_transaction.import.user
        ledger_account = csv_transaction.import.account

        # Sign decides direction once per row: a negative amount is a charge
        # (ledger account on src), non-negative is a refund/credit (ledger on
        # dest). Reused for reconciliation, the re-sync swap, and src/dest
        # assignment below.
        ledger_side = csv_transaction.amount_minor.negative? ? :src : :dest

        existing_source = TransactionSource.find_by(sourceable: csv_transaction)

        if existing_source
          ledger_transaction = existing_source.ledger_transaction
          canonical_source = ledger_transaction.transaction_sources.order(:created_at, :id).first

          unless canonical_source.id == existing_source.id
            ledger_transaction.mark_synced_by_secondary_source!(canonical_source, csv_transaction)
            next
          end

          # If the user re-parsed with a different sign (e.g. they toggled
          # invert_amount), the absolute amount is the same but src/dest need
          # to flip so the ledger account balances move in the correct
          # direction. Swap the existing src/dest in place — the counterpart
          # account stays the same; its kind may now read awkwardly relative
          # to the direction, but the balance-sheet side is correct and the
          # user can re-categorize from the transactions UI.
          ledger_account_was_src = ledger_transaction.src_account_id == ledger_account.id
          should_be_src = ledger_side == :src
          if ledger_account_was_src != should_be_src
            ledger_transaction.src_account, ledger_transaction.dest_account =
              ledger_transaction.dest_account, ledger_transaction.src_account
          end

          ledger_transaction.update!(
            amount_minor: csv_transaction.amount_minor.abs,
            transacted_at: csv_transaction.transacted_at,
            cleared_at: csv_transaction.posted_at,
            # The parsed version this transaction now reflects, not the clock: a
            # re-parse during this import stamps rows with its start time, which
            # must stay ahead of this stamp for the next import to apply it.
            synced_at: csv_transaction.synced_at || Time.current
          )
          next
        elsif (identity_target = find_identity_target(csv_transaction, ledger_account))
          # The export's stable id says this is a row a prior import already
          # turned into a ledger transaction. Attach by identity before any
          # heuristic runs, so a description that changed between exports (a
          # pending placeholder vs. the posted merchant descriptor) can't
          # produce a duplicate charge (#253).
          attach_to_existing(identity_target, csv_transaction)
          next
        elsif (match = Transaction::Reconcile.call(
          ledger_account: ledger_account,
          amount_minor: csv_transaction.amount_minor.abs,
          currency_id: ledger_account.currency_id,
          transacted_at: csv_transaction.transacted_at,
          description: csv_transaction.description,
          ledger_side: ledger_side,
          incoming_source: csv_transaction
        ))
          attach_to_existing(match, csv_transaction)
          next
        elsif (target = find_merged_duplicate_target(csv_transaction, ledger_account))
          # The row was already imported and then consolidated into a transfer,
          # so Transaction::Reconcile excludes its (now zeroed, merged) ledger
          # transaction from the candidate set. Attach this re-imported row to
          # the same merged original instead of creating a duplicate (#184).
          attach_to_existing(target, csv_transaction)
          next
        else
          transaction = Transaction.new
        end

        # Csv::Transaction#description is `""` when the user mapped no
        # description column or the row's cells are blank. Account names
        # can't be blank, and ImportRule matching against an empty string
        # has no useful semantics, so fall back to a placeholder. Users can
        # rename the resulting "(no description)" account afterwards.
        # The placeholder names no party, so money in is not a refund of money out.
        description_for_import = csv_transaction.description.presence || "(no description)"

        rule = user.import_rules.for_description(description_for_import).first
        rule_account = rule&.account
        bs_rule_account = rule_account if rule_account&.balance_sheet?

        counterpart = if rule_account && !bs_rule_account
          rule_account
        else
          Account.counterpart_for_import(user: user, description: description_for_import, ledger_side: ledger_side, currency: ledger_account.currency, refundable: csv_transaction.description.present?)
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
        transaction.description = description_for_import
        transaction.amount_minor = csv_transaction.amount_minor.abs
        transaction.currency = ledger_account.currency
        transaction.transacted_at = csv_transaction.transacted_at
        transaction.cleared_at = csv_transaction.posted_at
        transaction.synced_at = csv_transaction.synced_at || Time.current
        begin
          Transaction.transaction do
            transaction.save!
            TransactionSource::Attach.call(transaction: transaction, sourceable: csv_transaction)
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

    import.update!(state: "imported", imported_at: Time.current, error: nil)
  end

  private

    # Attach a re-imported row to the ledger transaction that already
    # represents it and stamp that transaction's synced_at, unless its
    # canonical source has a change still waiting for import.
    def attach_to_existing(target, csv_transaction)
      Transaction.transaction do
        canonical_source = target.transaction_sources.order(:created_at, :id).first
        TransactionSource::Attach.call(transaction: target, sourceable: csv_transaction)
        target.mark_synced_by_secondary_source!(canonical_source, csv_transaction)
      end
    rescue TransactionSource::Attach::MismatchedTransaction
      # Another import handled this source; skip this row.
    end

    # Recognize a re-imported row by the export's stable per-transaction id.
    # Find prior Csv::Transaction rows from *other* imports into the *same*
    # ledger account with the same remote_id and return the single ledger
    # transaction they belong to. Identity is exact, so unlike
    # find_merged_duplicate_target this ignores description, sign, and merge
    # state: a live, merged (zeroed), or excluded original all qualify. An
    # export that repeats an id (a pending row and its posted replacement)
    # imports every such row, and a single prior transaction cannot stand for
    # two of them, so identity abstains for the whole group and the heuristics
    # decide row by row, exactly as they do for an import with no id column.
    def find_identity_target(csv_transaction, ledger_account)
      return nil if csv_transaction.remote_id.blank?

      repeated_in_this_import = Csv::Transaction
        .where(import_id: csv_transaction.import_id, remote_id: csv_transaction.remote_id)
        .where.not(id: csv_transaction.id)
        .exists?
      return nil if repeated_in_this_import

      prior_csv_ids = Csv::Transaction
        .joins(:import)
        .where(csv_imports: { account_id: ledger_account.id })
        .where.not(import_id: csv_transaction.import_id)
        .where(remote_id: csv_transaction.remote_id)
        .select(:id)

      # Only the 0 / 1 / 2+ distinction matters, so cap the scan at two rows.
      ledger_transaction_ids = TransactionSource
        .where(sourceable_type: "Csv::Transaction", sourceable_id: prior_csv_ids)
        .distinct
        .limit(2)
        .pluck(:transaction_id)

      # 0 or 2+ distinct matches: nothing to adopt, or the id column is not
      # actually unique; fall through to the heuristics rather than guess.
      return nil unless ledger_transaction_ids.size == 1

      Transaction.find(ledger_transaction_ids.first)
    end

    # Description-based fallback for imports that mapped no id column (or whose
    # id found nothing) when Transaction::Reconcile abstained — for example a
    # live sourceless charge and a merged original both matching (#158):
    # recognize a re-imported statement line whose prior CSV row was already
    # consolidated (merged) into a transfer. Transaction::Reconcile excludes
    # merged transactions and merge results from its candidate set, so an
    # overlapping re-import of an already-merged row would otherwise create a
    # duplicate ledger transaction and double-count the balance (#184). Find a
    # prior Csv::Transaction from a *different* import into the *same* ledger
    # account with identical content (signed amount, same calendar day,
    # case-insensitively equal description) whose ledger transaction reconcile
    # skipped only because it is a zeroed merged original, and return that single
    # transaction so the new row attaches there instead of duplicating.
    def find_merged_duplicate_target(csv_transaction, ledger_account)
      return nil if csv_transaction.description.blank?

      prior_csv_ids = Csv::Transaction
        .joins(:import)
        .where(csv_imports: { account_id: ledger_account.id })
        .where.not(import_id: csv_transaction.import_id)
        .where(amount_minor: csv_transaction.amount_minor)
        .where("LOWER(csv_transactions.description) = LOWER(?)", csv_transaction.description)
        .where(transacted_at: csv_transaction.transacted_at.beginning_of_day..csv_transaction.transacted_at.end_of_day)
        .select(:id)

      # Only the 0 / 1 / 2+ distinction matters below, so cap the scan at two rows.
      ledger_transaction_ids = TransactionSource
        .where(sourceable_type: "Csv::Transaction", sourceable_id: prior_csv_ids)
        .distinct
        .limit(2)
        .pluck(:transaction_id)

      # 0 or 2+ distinct matches: ambiguous, fall through and create a new
      # transaction rather than guess (mirrors reconcile's conservative nil).
      return nil unless ledger_transaction_ids.size == 1

      target = Transaction.find(ledger_transaction_ids.first)
      # Only act on reconcile's gap: a zeroed *original* (merged_into_id set),
      # which is also the row that survives a later Transaction::Unmerge. A CSV
      # source is never attached to a merge *result* (results are created
      # sourceless and reconcile excludes them). A live/unmerged single match
      # means reconcile deliberately abstained, so defer to it and fall through.
      target.merged_into_id.present? ? target : nil
    end
end
