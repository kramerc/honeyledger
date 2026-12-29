require "test_helper"

class Lunchflow::ImportTransactionsJobTest < ActiveJob::TestCase
  include Turbo::Streams::StreamName

  setup do
    @user = users(:one)
    @currency = currencies(:usd)

    # Clear any aggregator transactions that would be imported from fixtures (linked via Account.sourceable)
    linked_lf_ids = AccountSource.where(sourceable_type: "Lunchflow::Account").pluck(:sourceable_id)
    Lunchflow::Transaction.where(account_id: linked_lf_ids).destroy_all
  end

  test "imports expense transaction (negative amount)" do
    lf_account, lf_bank_account = create_linked_lunchflow_account

    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account,
      remote_id: "lf_expense_1",
      amount: "-50.00",
      currency: "USD",
      description: "Coffee Shop",
      merchant: "Starbucks",
      pending: false,
      date: 2.days.ago.to_date
    )

    assert_difference "Transaction.count", 1 do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    end

    transaction = lf_transaction.ledger_transactions.first
    assert_not_nil transaction
    assert_equal @user, transaction.user
    assert_equal lf_bank_account, transaction.src_account
    assert_equal "Starbucks", transaction.description
    assert_equal "expense", transaction.dest_account.kind
    assert_equal 5000, transaction.amount_minor
    assert_not_nil transaction.cleared_at
    assert_includes lf_transaction.ledger_transactions, transaction
  end

  test "imports revenue transaction (positive amount)" do
    lf_account, lf_bank_account = create_linked_lunchflow_account

    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account,
      remote_id: "lf_revenue_1",
      amount: "2500.00",
      currency: "USD",
      description: "Salary",
      merchant: nil,
      pending: false,
      date: 3.days.ago.to_date
    )

    assert_difference "Transaction.count", 1 do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    end

    transaction = lf_transaction.ledger_transactions.first
    assert_not_nil transaction
    assert_equal @user, transaction.user
    assert_equal lf_bank_account, transaction.dest_account
    assert_equal "Salary", transaction.description
    assert_equal "revenue", transaction.src_account.kind
    assert_equal 250000, transaction.amount_minor
  end

  test "uses merchant over description" do
    lf_account, _ = create_linked_lunchflow_account

    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account,
      remote_id: "lf_merchant_1",
      amount: "-25.00",
      currency: "USD",
      description: "POS DEBIT 12345",
      merchant: "Whole Foods",
      pending: false,
      date: 1.day.ago.to_date
    )

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)

    transaction = lf_transaction.ledger_transactions.first
    assert_equal "Whole Foods", transaction.description
  end

  test "updates existing transaction when Lunch Flow transaction is updated" do
    lf_account, _ = create_linked_lunchflow_account

    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account,
      remote_id: "lf_update",
      amount: "-75.00",
      currency: "USD",
      description: "Original Description",
      merchant: "Original Merchant",
      pending: false,
      date: 1.day.ago.to_date
    )

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)

    transaction = lf_transaction.ledger_transactions.first
    original_synced_at = transaction.synced_at

    travel 2.seconds

    lf_transaction.update!(
      amount: "-85.00",
      synced_at: Time.current
    )

    assert_no_difference "Transaction.count" do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    end

    transaction.reload
    assert_equal 8500, transaction.amount_minor
    assert transaction.synced_at > original_synced_at
  end

  test "canonical resync with drifted merchant does not create a new counterpart account" do
    lf_account, lf_bank_account = create_linked_lunchflow_account

    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account,
      remote_id: "lf_drift",
      amount: "-50.00",
      currency: "USD",
      description: "POS PURCHASE",
      merchant: "Coffee Shop",
      pending: false,
      date: 2.days.ago.to_date
    )

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)

    transaction = lf_transaction.ledger_transactions.first
    original_dest_account_id = transaction.dest_account_id
    original_description = transaction.description
    original_synced_at = transaction.synced_at

    travel 2.seconds

    lf_transaction.update!(
      merchant: "Coffee Shop - 100 Main St SOMECITY US - Card Ending In 0000",
      synced_at: Time.current
    )

    assert_no_difference "Transaction.count" do
      assert_no_difference "Account.count" do
        Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
      end
    end

    transaction.reload
    assert_equal lf_bank_account, transaction.src_account
    assert_equal original_dest_account_id, transaction.dest_account_id
    assert_equal original_description, transaction.description
    assert transaction.synced_at > original_synced_at
  end

  test "canonical resync with drifted merchant preserves balance-sheet rule target" do
    lf_account, lf_bank_account = create_linked_lunchflow_account

    savings_account = Account.create!(user: @user, currency: @currency, name: "Savings", kind: :asset)
    ImportRule.create!(user: @user, account: savings_account, match_pattern: "TRANSFER TO SAVINGS", match_type: :contains)

    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account,
      remote_id: "lf_drift_rule",
      amount: "-500.00",
      currency: "USD",
      description: "POS PURCHASE",
      merchant: "TRANSFER TO SAVINGS",
      pending: false,
      date: 1.day.ago.to_date
    )

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)

    transaction = lf_transaction.ledger_transactions.first
    assert_equal lf_bank_account, transaction.src_account
    assert_equal savings_account, transaction.dest_account

    travel 2.seconds

    lf_transaction.update!(
      merchant: "TRANSFER TO SAVINGS - REF 9999 - Card Ending In 0000",
      synced_at: Time.current
    )

    assert_no_difference "Account.count" do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    end

    transaction.reload
    assert_equal savings_account, transaction.dest_account
    assert_equal "TRANSFER TO SAVINGS", transaction.description
  end

  test "pending transaction has nil cleared_at" do
    lf_account, _ = create_linked_lunchflow_account

    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account,
      remote_id: "lf_pending_1",
      amount: "-15.00",
      currency: "USD",
      description: "Pending Purchase",
      pending: true,
      date: Date.current
    )

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)

    transaction = lf_transaction.ledger_transactions.first
    assert_nil transaction.cleared_at
  end

  test "imports succeed when merchant differs only in case from existing expense account" do
    lf_account, _ = create_linked_lunchflow_account

    existing_expense = Account.create!(user: @user, currency: @currency, name: "Sample Merchant", kind: :expense)

    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account,
      remote_id: "lf_case_collision",
      amount: "-12.50",
      currency: "USD",
      description: "POS DEBIT 555",
      merchant: "SAMPLE MERCHANT",
      pending: false,
      date: 1.day.ago.to_date
    )

    assert_difference "Transaction.count", 1 do
      assert_no_difference "Account.count" do
        Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
      end
    end

    transaction = lf_transaction.ledger_transactions.first
    assert_equal existing_expense, transaction.dest_account
  end

  test "uses account rule to route expense transaction" do
    lf_account, _ = create_linked_lunchflow_account

    grocery_account = Account.create!(user: @user, currency: @currency, name: "Groceries", kind: :expense)
    ImportRule.create!(user: @user, account: grocery_account, match_pattern: "WHOLEFDS", match_type: :contains)

    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account,
      remote_id: "lf_rule_expense",
      amount: "-45.00",
      currency: "USD",
      description: "WHOLEFDS MKT #10234",
      date: 1.day.ago,
      pending: false
    )

    assert_difference "Transaction.count", 1 do
      assert_no_difference "Account.count" do
        Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
      end
    end

    transaction = lf_transaction.ledger_transactions.first
    assert_equal grocery_account, transaction.dest_account
  end

  test "auto-merges when import rule matches balance sheet account and duplicate exists" do
    lf_account_a, bank_a = create_linked_lunchflow_account(remote_id: 801, name: "Bank A")
    lf_account_b, bank_b = create_linked_lunchflow_account(remote_id: 802, name: "Bank B")

    # Import from bank_b first (no rule) — creates revenue → bank_b
    Lunchflow::Transaction.create!(
      account: lf_account_b,
      remote_id: "lf_dup",
      amount: "500.00",
      currency: "USD",
      description: "TRANSFER FROM A",
      date: 2.days.ago,
      pending: false
    )
    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account_b.id)

    # Create import rule mapping "TRANSFER TO B" to bank_b (asset)
    ImportRule.create!(user: @user, account: bank_b, match_pattern: "TRANSFER TO B", match_type: :contains)

    # Import from bank_a (BS rule) — creates expense first, then auto-merge finds the
    # revenue→bank_b duplicate and merges both into a bank_a→bank_b transfer
    Lunchflow::Transaction.create!(
      account: lf_account_a,
      remote_id: "lf_transfer",
      amount: "-500.00",
      currency: "USD",
      description: "TRANSFER TO B",
      date: 2.days.ago,
      pending: false
    )

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account_a.id)

    # Both originals should be zeroed and merged via Transaction::Merge
    unmerged = @user.transactions.unmerged.where(amount_minor: 50000)
    assert_equal 1, unmerged.count

    merged = unmerged.first
    assert_equal bank_a, merged.src_account
    assert_equal bank_b, merged.dest_account
    assert_equal 50000, merged.amount_minor
  end

  test "skips excluded transactions during reimport" do
    lf_account, _ = create_linked_lunchflow_account

    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account,
      remote_id: 999,
      amount: "-50.00",
      currency: "USD",
      description: "Excluded Transaction",
      merchant: "Excluded Merchant",
      pending: false,
      date: 2.days.ago.to_date
    )

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    transaction = lf_transaction.ledger_transactions.first

    Transaction::Exclude.new(transaction, user: @user).call
    original_synced_at = transaction.reload.synced_at

    travel 2.seconds
    lf_transaction.update!(synced_at: Time.current)

    assert_no_difference "Transaction.count" do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    end

    assert_equal original_synced_at, transaction.reload.synced_at
  end

  test "exclude rule auto-excludes imported transaction" do
    lf_account, _ = create_linked_lunchflow_account

    ImportRule.create!(user: @user, match_pattern: "SPAM", match_type: :contains, exclude: true)

    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account,
      remote_id: 998,
      amount: "-10.00",
      currency: "USD",
      description: "SPAM Transaction",
      merchant: "SPAM Merchant",
      pending: false,
      date: 1.day.ago.to_date
    )

    assert_difference "Transaction.count", 1 do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    end

    transaction = lf_transaction.ledger_transactions.first
    assert transaction.excluded?
  end

  test "aggregates sidebar broadcasts to one per affected account regardless of row count" do
    lf_account, lf_bank_account = create_linked_lunchflow_account

    expense_account = Account.create!(user: @user, currency: @currency, name: "Coffee", kind: :expense)

    3.times do |i|
      Lunchflow::Transaction.create!(
        account: lf_account,
        remote_id: "lf_agg_#{i}",
        amount: "-#{i + 1}.00",
        currency: "USD",
        description: "Coffee",
        merchant: "Coffee",
        pending: false,
        date: i.days.ago.to_date
      )
    end

    streams = capture_turbo_stream_broadcasts([ @user, :sidebar ]) do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    end

    targets = streams.select { |s| s["action"] == "update" }.map { |s| s["target"] }
    # The expense account's balance moved too, but it is not listed in the sidebar.
    assert_equal [ ActionView::RecordIdentifier.dom_id(lf_bank_account, :sidebar_link) ], targets
    refute_includes targets, ActionView::RecordIdentifier.dom_id(expense_account, :sidebar_link)
  end

  test "broadcasts nothing when there are no aggregator transactions to import" do
    lf_account, _ = create_linked_lunchflow_account

    streams = capture_turbo_stream_broadcasts([ @user, :sidebar ]) do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    end

    assert_empty streams
  end

  test "auto-merge broadcasts include counterparty accounts from merged candidates" do
    lf_account_a, bank_a = create_linked_lunchflow_account(remote_id: 901, name: "Bank A")
    lf_account_b, bank_b = create_linked_lunchflow_account(remote_id: 902, name: "Bank B")

    # First import from bank_b: creates a revenue -> bank_b transaction; revenue account is
    # auto-created here and will be affected again when Merge zeroes out the candidate.
    Lunchflow::Transaction.create!(
      account: lf_account_b,
      remote_id: "broadcast_dup",
      amount: "500.00",
      currency: "USD",
      description: "TRANSFER FROM A",
      date: 2.days.ago,
      pending: false
    )
    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account_b.id)
    revenue_counterparty = @user.accounts.find_by!(name: "TRANSFER FROM A", kind: :revenue)

    # Rule maps TRANSFER TO B -> bank_b, so auto-merge kicks in on the bank_a import.
    ImportRule.create!(user: @user, account: bank_b, match_pattern: "TRANSFER TO B", match_type: :contains)

    Lunchflow::Transaction.create!(
      account: lf_account_a,
      remote_id: "broadcast_transfer",
      amount: "-500.00",
      currency: "USD",
      description: "TRANSFER TO B",
      date: 2.days.ago,
      pending: false
    )

    streams = capture_turbo_stream_broadcasts([ @user, :sidebar ]) do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account_a.id)
    end

    targets = streams.select { |s| s["action"] == "update" }.map { |s| s["target"] }
    # Broadcasts must cover every sidebar account whose balance moved during the job:
    # the two bank accounts from the final transfer. The revenue counterparty's balance
    # was reversed when its transaction was absorbed into the merge, but revenue
    # accounts are not listed in the sidebar.
    assert_includes targets, ActionView::RecordIdentifier.dom_id(bank_a, :sidebar_link)
    assert_includes targets, ActionView::RecordIdentifier.dom_id(bank_b, :sidebar_link)
    refute_includes targets, ActionView::RecordIdentifier.dom_id(revenue_counterparty, :sidebar_link)
    # Each affected account should appear exactly once (aggregation).
    assert_equal targets.uniq.size, targets.size
  end

  test "adopts an orphan ledger transaction when an institution is reconnected with new IDs" do
    original_lunchflow_account, ledger_account = create_linked_lunchflow_account(remote_id: 1001, name: "Reconnected LF Account")

    original_lunchflow_transaction = Lunchflow::Transaction.create!(
      account: original_lunchflow_account,
      remote_id: "lf_original",
      amount: "-50.00",
      currency: "USD",
      description: "Coffee Shop",
      pending: false,
      date: 2.days.ago.to_date
    )

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: original_lunchflow_account.id)
    original_ledger_transaction = original_lunchflow_transaction.ledger_transactions.first!

    ledger_account.account_sources.destroy_all

    reissued_lunchflow_account = Lunchflow::Account.create!(
      connection: original_lunchflow_account.connection,
      remote_id: 1002,
      name: original_lunchflow_account.name,
      currency: original_lunchflow_account.currency,
      balance: original_lunchflow_account.balance
    )

    reissued_lunchflow_transaction = Lunchflow::Transaction.create!(
      account: reissued_lunchflow_account,
      remote_id: "lf_reissued",
      amount: original_lunchflow_transaction.amount,
      currency: original_lunchflow_transaction.currency,
      description: original_lunchflow_transaction.description,
      pending: false,
      date: original_lunchflow_transaction.date
    )

    ledger_account.account_sources.create!(sourceable: reissued_lunchflow_account)

    assert_no_difference -> { Transaction.unmerged.where("src_account_id = :id OR dest_account_id = :id", id: ledger_account.id).count } do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: reissued_lunchflow_account.id)
    end

    original_ledger_transaction.reload
    assert_includes original_ledger_transaction.transaction_sources.map(&:sourceable), reissued_lunchflow_transaction
  end

  test "adopts a stale Simplefin orphan with a longer description when importing a truncated Lunchflow merchant" do
    full_description = "Recurring vendor charge with extended detail in the description"
    truncated_description = full_description[0, 32]

    bank_account = Account.create!(
      user: @user, currency: @currency, name: "Cross-aggregator Checking", kind: :asset
    )

    stale_sf_account = Simplefin::Account.create!(
      connection: simplefin_connections(:one),
      remote_id: "acc_stale_for_lf",
      name: "Old SF Checking",
      currency: "USD",
      balance: "1000.00"
    )
    stale_sf_transaction = Simplefin::Transaction.create!(
      account: stale_sf_account,
      remote_id: "txn_stale_full",
      amount: "-20.00",
      description: full_description,
      posted: 2.days.ago,
      transacted_at: 2.days.ago,
      pending: false
    )
    expense_account = Account.create!(
      user: @user, currency: @currency, name: full_description, kind: :expense
    )
    original_ledger_transaction = create_sourced_transaction(
      user: @user, src_account: bank_account, dest_account: expense_account,
      amount_minor: 2000, currency: @currency, description: full_description,
      transacted_at: 2.days.ago, sourceable: stale_sf_transaction, synced_at: 2.days.ago
    )

    # User now relinks to a fresh Lunch Flow account whose merchant text is the 32-char
    # truncation of the SimpleFIN description we already imported.
    new_lf_account = Lunchflow::Account.create!(
      connection: lunchflow_connections(:one),
      remote_id: 8888,
      name: "Cross-aggregator Checking",
      institution_name: "Test Bank",
      provider: "finicity",
      currency: "USD",
      status: "ACTIVE",
      balance: "1000.00"
    )
    bank_account.account_sources.create!(sourceable: new_lf_account)
    new_lf_transaction = Lunchflow::Transaction.create!(
      account: new_lf_account,
      remote_id: "txn_lf_truncated",
      amount: "-20.00",
      currency: "USD",
      description: "",
      merchant: truncated_description,
      pending: false,
      date: 2.days.ago.to_date
    )

    assert_no_difference -> {
      Transaction.unmerged.where("src_account_id = :id OR dest_account_id = :id", id: bank_account.id).count
    } do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: new_lf_account.id)
    end

    original_ledger_transaction.reload
    assert_includes original_ledger_transaction.transaction_sources.map(&:sourceable), new_lf_transaction
    assert_equal expense_account, original_ledger_transaction.dest_account
    assert_equal full_description, original_ledger_transaction.description, "user-facing description should be preserved on the adopted row"
  end

  test "adopts an existing Simplefin-sourced ledger transaction when a Lunch Flow copy arrives a few days off (#158)" do
    lf_account, bank_account = create_linked_lunchflow_account(remote_id: 7777, name: "Dual Aggregator Checking")

    # The same ledger account is also linked to a live SimpleFIN account.
    sf_account = Simplefin::Account.create!(
      connection: simplefin_connections(:one), remote_id: "acc_dual_sf",
      name: "Dual Aggregator Checking", currency: "USD", balance: "1000.00"
    )
    bank_account.account_sources.create!(sourceable: sf_account)

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_dual", amount: "-40.03",
      description: "Merchant X",
      posted: Time.zone.parse("2026-04-23 12:00:00"),
      transacted_at: Time.zone.parse("2026-04-23 12:00:00"), pending: false
    )
    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    original = sf_transaction.ledger_transactions.first!

    # Lunch Flow reports the same charge two days earlier (auth vs post skew).
    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "lf_dual", amount: "-40.03",
      currency: "USD", description: "Merchant X", pending: false, date: "2026-04-21"
    )

    assert_no_difference -> { Transaction.count } do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    end

    original.reload
    assert_includes original.transaction_sources.map(&:sourceable), lf_transaction,
      "the off-by-two-day Lunch Flow copy should attach to the existing SimpleFIN row"
  end

  test "attaches a single-spaced Lunch Flow merchant to a padded SimpleFIN description (#401)" do
    lunchflow_account, bank_account = create_linked_lunchflow_account(remote_id: 5555, name: "Padded Card")
    simplefin_account = Simplefin::Account.create!(
      connection: simplefin_connections(:one), remote_id: "acc_padded_sf",
      name: "Padded Card", currency: "USD", balance: "1000.00"
    )
    bank_account.account_sources.create!(sourceable: simplefin_account)

    simplefin_transaction = Simplefin::Transaction.create!(
      account: simplefin_account, remote_id: "sf_padded", amount: "-18.50",
      description: "SAMPLE VENDOR.COM      SAMPLE VENDOR.COM   OR SAMPLE",
      posted: 2.days.ago, transacted_at: 2.days.ago, pending: false
    )
    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: simplefin_account.id)
    original = simplefin_transaction.ledger_transactions.first!

    lunchflow_transaction = Lunchflow::Transaction.create!(
      account: lunchflow_account, remote_id: "lf_single_spaced", amount: "-18.50",
      currency: "USD", description: "", merchant: "SAMPLE VENDOR.COM SAMPLE VENDOR.COM OR SAMPLE",
      pending: false, date: 2.days.ago.to_date
    )

    assert_no_difference -> { Transaction.count } do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lunchflow_account.id)
    end

    original.reload
    assert_includes original.transaction_sources.map(&:sourceable), lunchflow_transaction
    assert_equal "SAMPLE VENDOR.COM      SAMPLE VENDOR.COM   OR SAMPLE", original.description,
      "first writer's description must remain canonical"
  end

  test "attaches a Lunch Flow copy onto an auto-merged Simplefin payment a few days off (#158)" do
    lf_account, credit_card = create_linked_lunchflow_account(remote_id: 6666, name: "Dual Card")
    sf_account = Simplefin::Account.create!(
      connection: simplefin_connections(:one), remote_id: "acc_dual_merge_sf",
      name: "Dual Card", currency: "USD", balance: "1000.00"
    )
    credit_card.account_sources.create!(sourceable: sf_account)

    # SimpleFIN imports the card payment credit (positive amount → ledger on dest).
    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_payment", amount: "14.06",
      description: "Payment Thank You",
      posted: Time.zone.parse("2026-03-23 12:00:00"),
      transacted_at: Time.zone.parse("2026-03-23 12:00:00"), pending: false
    )
    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    original = sf_transaction.ledger_transactions.first!

    # Merge it with the paying account's debit into a checking → card transfer, as
    # AutoMerge would when both sides are imported.
    checking = Account.create!(user: @user, currency: @currency, name: "Paying Checking", kind: :asset)
    expense = Account.create!(user: @user, currency: @currency, name: "Card Payment", kind: :expense)
    paying_side = Transaction.create!(
      user: @user, src_account: checking, dest_account: expense,
      amount_minor: 1406, currency: @currency, description: "Payment Thank You",
      transacted_at: Time.zone.parse("2026-03-23 12:00:00")
    )
    merger = Transaction::Merge.new(original, paying_side, user: @user)
    assert merger.call, merger.errors.inspect
    head = merger.merged_transaction

    # Lunch Flow reports the same payment one day earlier.
    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "lf_payment", amount: "14.06",
      currency: "USD", description: "Payment Thank You", pending: false, date: "2026-03-22"
    )

    assert_no_difference -> { Transaction.count } do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    end

    original.reload
    head.reload
    assert_includes original.transaction_sources.map(&:sourceable), lf_transaction,
      "the Lunch Flow copy should attach onto the zeroed, auto-merged original"
    assert_equal 0, original.amount_minor, "the merged original must stay zeroed"
    assert_equal head.id, original.merged_into_id
    assert_equal 1406, head.amount_minor, "the surviving transfer head must be untouched"
  end

  test "bumps the ledger transaction's synced_at when re-encountering a secondary Lunch Flow source" do
    lf_account, bank_account = create_linked_lunchflow_account(remote_id: 9991, name: "Secondary Sync Bank")
    sf_account = Simplefin::Account.create!(
      connection: simplefin_connections(:one), remote_id: "acc_lf_secondary",
      name: "Secondary Sync Bank", currency: "USD", balance: "1000.00"
    )
    bank_account.account_sources.create!(sourceable: sf_account)
    simplefin_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_seq", amount: "-30.00",
      description: "Coffee", posted: 2.days.ago, transacted_at: 2.days.ago, pending: false
    )
    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    ledger = simplefin_transaction.ledger_transactions.first!

    lunchflow_transaction = Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "lf_secondary_sync", amount: "-30.00",
      currency: "USD", description: "Coffee", pending: false, date: 2.days.ago.to_date
    )
    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    ledger.reload
    secondary_synced_at = ledger.synced_at

    travel 2.seconds
    lunchflow_transaction.update!(synced_at: Time.current)

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)

    ledger.reload
    assert_operator ledger.synced_at, :>, secondary_synced_at,
      "ledger.synced_at must advance so the outer query stops re-matching this secondary source"
  end

  test "rolls back the iteration when TransactionSource::Attach hits a concurrent-job race" do
    lf_account, _ = create_linked_lunchflow_account(remote_id: 9992, name: "Race Bank")
    Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "lf_race", amount: "-10.00",
      currency: "USD", description: "Coffee", pending: false, date: 1.day.ago.to_date
    )

    assert_no_difference "Transaction.count" do
      TransactionSource::Attach.stub :call, ->(*) { raise TransactionSource::Attach::MismatchedTransaction, "race" } do
        Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
      end
    end
  end

  test "skips the row when the Reconcile-match attach hits a concurrent-job race" do
    lf_account, bank_account = create_linked_lunchflow_account(remote_id: 9993, name: "Reconcile Race Bank")
    expense = Account.create!(user: @user, name: "Coffee", kind: :expense, currency: @currency)

    Transaction.create!(
      user: @user, src_account: bank_account, dest_account: expense,
      amount_minor: 1000, currency: @currency, description: "Coffee",
      transacted_at: 1.day.ago
    )
    Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "lf_reconcile_race", amount: "-10.00",
      currency: "USD", description: "Coffee", pending: false, date: 1.day.ago.to_date
    )

    assert_no_difference [ "Transaction.count", "TransactionSource.count" ] do
      TransactionSource::Attach.stub :call, ->(*) { raise TransactionSource::Attach::MismatchedTransaction, "race" } do
        Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
      end
    end
  end

  test "imports a charge without adopting an equal same-day refund orphan (#159)" do
    lf_account, ledger_account = create_linked_lunchflow_account
    counterpart = Account.create!(user: @user, currency: @currency, name: "Coffee Shop", kind: :expense)
    day = 1.day.ago.to_date
    same_at = day.beginning_of_day + 12.hours

    charge_orphan = Transaction.create!(
      user: @user, currency: @currency,
      src_account: ledger_account, dest_account: counterpart,
      description: "Coffee Shop", amount_minor: 5000, transacted_at: same_at
    )
    refund_orphan = Transaction.create!(
      user: @user, currency: @currency,
      src_account: counterpart, dest_account: ledger_account,
      description: "Coffee Shop", amount_minor: 5000, transacted_at: same_at
    )

    # The incoming Lunch Flow row is a charge (ledger on src). It must adopt the
    # matching-direction charge orphan only — the equal same-day refund must be
    # left untouched and no duplicate created.
    lf_charge = Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "lf_charge",
      amount: "-50.00", currency: "USD",
      description: "Coffee Shop", merchant: nil,
      pending: false, date: day
    )

    assert_no_difference "Transaction.count" do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    end

    assert_includes charge_orphan.reload.transaction_sources.map(&:sourceable), lf_charge
    assert_empty refund_orphan.reload.transaction_sources
  end

  test "leaves a correctly-signed inbound transfer alone (#222 is inert for this feed)" do
    lf_account, lf_bank_account = create_linked_lunchflow_account(remote_id: 951, name: "Inbound OK Checking")

    lunchflow_transaction = Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "lf_inbound_positive", amount: "38.26",
      currency: "USD", description: "TRANSFERRED FROM ACCT ****0001",
      pending: false, date: Date.current - 1
    )

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)

    transaction = lunchflow_transaction.ledger_transactions.sole
    assert_equal lf_bank_account, transaction.dest_account
    assert_equal "revenue", transaction.src_account.kind
    assert_not lunchflow_transaction.transaction_sources.sole.direction_overridden?
  end

  test "flips a negative TRANSFERRED FROM row on Lunch Flow too (#222)" do
    lf_account, lf_bank_account = create_linked_lunchflow_account(remote_id: 952, name: "Inbound Flip Checking")

    lunchflow_transaction = Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "lf_inbound_negative", amount: "-38.26",
      currency: "USD", description: "TRANSFERRED FROM ACCT ****0001",
      pending: false, date: Date.current - 1
    )

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)

    transaction = lunchflow_transaction.ledger_transactions.sole
    assert_equal lf_bank_account, transaction.dest_account
    assert_equal "revenue", transaction.src_account.kind
    assert lunchflow_transaction.transaction_sources.sole.direction_overridden?
  end

  test "decides direction from the merchant string when one is present (#222)" do
    lf_account, lf_bank_account = create_linked_lunchflow_account(remote_id: 953, name: "Merchant Precedence Checking")

    # The job stores merchant in preference to description, so the override must be
    # evaluated against the same resolved string the ledger transaction ends up with.
    lunchflow_transaction = Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "lf_merchant_precedence", amount: "-38.26",
      currency: "USD", merchant: "Coffee Shop",
      description: "TRANSFERRED FROM ACCT ****0001",
      pending: false, date: Date.current - 1
    )

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)

    transaction = lunchflow_transaction.ledger_transactions.sole
    assert_equal lf_bank_account, transaction.src_account
    assert_equal "Coffee Shop", transaction.description
    assert_not lunchflow_transaction.transaction_sources.sole.direction_overridden?
  end

  test "a change a refresh saves during the import is picked up by the next import" do
    lf_account, _ = create_linked_lunchflow_account(remote_id: 931, name: "Mid Import Bank")
    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "lf_mid_import", amount: "-30.00", currency: "USD",
      description: "Coffee", pending: false, date: 2.days.ago.to_date, synced_at: Time.current
    )
    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    ledger = lf_transaction.ledger_transactions.first!
    assert_equal lf_transaction.reload.synced_at, ledger.synced_at,
      "the ledger records the source version it reflects, not the clock"

    travel 1.minute
    lf_transaction.update!(amount: "-35.00", synced_at: Time.current)

    # A refresh saves another change after this import has loaded the -35.00 row.
    original_find_by = TransactionSource.method(:find_by)
    concurrent_refresh = lambda do |*args, **kwargs|
      travel 1.second
      lf_transaction.update!(amount: "-40.00", synced_at: Time.current)
      original_find_by.call(*args, **kwargs)
    end
    TransactionSource.stub :find_by, concurrent_refresh do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    end
    assert_equal 3500, ledger.reload.amount_minor

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    assert_equal 4000, ledger.reload.amount_minor
  end

  test "reloads the user's connection pages once the import finishes" do
    lf_account, _lf_bank_account = create_linked_lunchflow_account
    stream = stream_name_from([ lf_account.connection.user, :connections ])

    perform_enqueued_jobs(only: Turbo::Streams::BroadcastStreamJob) do
      assert_broadcasts(stream, 1) do
        Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
      end
    end
  end

  test "books an inbound row as a refund against the matching expense account" do
    lf_account, bank_account = create_linked_lunchflow_account
    expense_account = Account.create!(user: @user, currency: @currency, name: "Sample Store", kind: :expense)
    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "refund_1", amount: "6.62", currency: "USD",
      description: "Aggregator description", merchant: "SAMPLE STORE", pending: false, date: 1.day.ago.to_date
    )

    assert_no_difference "Account.count" do
      Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    end

    transaction = lf_transaction.ledger_transactions.sole
    assert_equal expense_account, transaction.src_account
    assert_equal bank_account, transaction.dest_account
    assert_equal(-662, expense_account.reload.balance_minor)
    assert_equal 662, bank_account.reload.balance_minor
  end

  test "a rule naming a revenue account overrides the refund lookup" do
    lf_account, bank_account = create_linked_lunchflow_account
    Account.create!(user: @user, currency: @currency, name: "Sample Store", kind: :expense)
    salary_account = Account.create!(user: @user, currency: @currency, name: "Salary", kind: :revenue)
    ImportRule.create!(user: @user, account: salary_account, match_pattern: "Sample Store", match_type: :exact)
    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "refund_rule", amount: "100.00", currency: "USD",
      description: "Aggregator description", merchant: "Sample Store", pending: false, date: 1.day.ago.to_date
    )

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)

    assert_equal salary_account, lf_transaction.ledger_transactions.sole.src_account
  end

  private

    def create_linked_lunchflow_account(remote_id: 901, name: "LF Test Checking")
      lf_account = Lunchflow::Account.create!(
        connection: lunchflow_connections(:one),
        remote_id: remote_id,
        name: name,
        currency: "USD",
        balance: "1000.00"
      )

      lf_bank_account = Account.create!(
        user: @user,
        currency: @currency,
        name: "Linked #{name}",
        kind: :asset
      )
      AccountSource.create!(account: lf_bank_account, sourceable: lf_account)

      [ lf_account, lf_bank_account ]
    end
end
