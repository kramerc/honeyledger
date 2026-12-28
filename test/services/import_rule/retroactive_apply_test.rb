require "test_helper"

class ImportRule::RetroactiveApplyTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @currency = currencies(:usd)
    @bank_account = accounts(:linked_asset) # linked via fixture account_sources
    @original_expense = Account.create!(user: @user, name: "Old Groceries", kind: :expense, currency: @currency)
    @new_expense = Account.create!(user: @user, name: "Groceries", kind: :expense, currency: @currency)

    @setup_simplefin_transaction = Simplefin::Transaction.create!(
      account: simplefin_accounts(:linked_one),
      remote_id: "retro_setup_1",
      amount: "-50.00",
      description: "GROCERY STORE #123",
      transacted_at: 1.day.ago,
      posted: 1.day.ago
    )
    @imported_transaction = create_sourced_transaction(
      user: @user,
      src_account: @bank_account,
      dest_account: @original_expense,
      amount_minor: 5000,
      currency: @currency,
      description: "GROCERY STORE #123",
      transacted_at: 1.day.ago,
      sourceable: @setup_simplefin_transaction
    )

    @rule = ImportRule.create!(
      user: @user,
      account: @new_expense,
      match_pattern: "GROCERY",
      match_type: :contains,
      priority: 10
    )
  end

  test "preview returns changes for matching transactions" do
    service = ImportRule::RetroactiveApply.new(user: @user)
    changes = service.preview

    matching = changes.find { |c| c.transaction.id == @imported_transaction.id }
    assert_not_nil matching
    assert_equal @original_expense, matching.old_account
    assert_equal @new_expense, matching.new_account
    assert_equal :expense, matching.direction
  end

  test "preview skips transactions already matching the rule account" do
    @imported_transaction.update!(dest_account: @new_expense)

    service = ImportRule::RetroactiveApply.new(user: @user)
    changes = service.preview

    assert_not changes.any? { |c| c.transaction.id == @imported_transaction.id }
  end

  test "preview skips merged transactions" do
    @imported_transaction.update_columns(merged_into_id: @imported_transaction.id)

    service = ImportRule::RetroactiveApply.new(user: @user)
    changes = service.preview

    assert_not changes.any? { |c| c.transaction.id == @imported_transaction.id }
  end

  test "preview skips split transactions" do
    @imported_transaction.update_columns(split: true)

    service = ImportRule::RetroactiveApply.new(user: @user)
    changes = service.preview

    assert_not changes.any? { |c| c.transaction.id == @imported_transaction.id }
  end

  test "preview skips opening balance transactions" do
    @imported_transaction.update_columns(opening_balance: true)

    service = ImportRule::RetroactiveApply.new(user: @user)
    changes = service.preview

    assert_not changes.any? { |c| c.transaction.id == @imported_transaction.id }
  end

  test "preview skips transactions without sourceable" do
    manual_transaction = Transaction.create!(
      user: @user,
      src_account: @bank_account,
      dest_account: @original_expense,
      amount_minor: 1000,
      currency: @currency,
      description: "GROCERY STORE #456",
      transacted_at: 1.day.ago
    )

    service = ImportRule::RetroactiveApply.new(user: @user)
    changes = service.preview

    assert_not changes.any? { |c| c.transaction.id == manual_transaction.id }
  end

  test "preview handles revenue transactions" do
    revenue_account = Account.create!(user: @user, name: "Old Revenue", kind: :revenue, currency: @currency)
    new_revenue = Account.create!(user: @user, name: "Grocery Refund", kind: :revenue, currency: @currency)

    revenue_transaction = create_sourced_transaction(
      user: @user,
      src_account: revenue_account,
      dest_account: @bank_account,
      amount_minor: 2000,
      currency: @currency,
      description: "PAYROLL DEPOSIT",
      transacted_at: 1.day.ago,
      sourceable: simplefin_transactions(:transaction_two)
    )

    refund_rule = ImportRule.create!(
      user: @user,
      account: new_revenue,
      match_pattern: "PAYROLL",
      match_type: :contains,
      priority: 5
    )

    service = ImportRule::RetroactiveApply.new(user: @user)
    changes = service.preview

    matching = changes.find { |c| c.transaction.id == revenue_transaction.id }
    assert_not_nil matching
    assert_equal revenue_account, matching.old_account
    assert_equal new_revenue, matching.new_account
    assert_equal :revenue, matching.direction
  end

  test "apply updates counterpart accounts" do
    service = ImportRule::RetroactiveApply.new(user: @user)
    count = service.apply

    assert count > 0
    @imported_transaction.reload
    assert_equal @new_expense, @imported_transaction.dest_account
    assert_equal @bank_account, @imported_transaction.src_account
  end

  test "apply updates account balances correctly" do
    @bank_account.reset_balance
    @original_expense.reset_balance
    @new_expense.reset_balance

    old_expense_balance_before = @original_expense.reload.balance_minor
    new_expense_balance_before = @new_expense.reload.balance_minor

    service = ImportRule::RetroactiveApply.new(user: @user)
    service.apply

    @original_expense.reload
    @new_expense.reload

    assert_equal old_expense_balance_before - 5000, @original_expense.balance_minor
    assert_equal new_expense_balance_before + 5000, @new_expense.balance_minor
  end

  test "apply updates src_account for revenue transactions" do
    revenue_account = Account.create!(user: @user, name: "Old Salary", kind: :revenue, currency: @currency)
    new_revenue = Account.create!(user: @user, name: "Salary", kind: :revenue, currency: @currency)

    revenue_transaction = create_sourced_transaction(
      user: @user,
      src_account: revenue_account,
      dest_account: @bank_account,
      amount_minor: 100_000,
      currency: @currency,
      description: "EMPLOYER PAYROLL",
      transacted_at: 1.day.ago,
      sourceable: simplefin_transactions(:transaction_two)
    )

    ImportRule.create!(
      user: @user,
      account: new_revenue,
      match_pattern: "EMPLOYER PAYROLL",
      match_type: :exact,
      priority: 20
    )

    service = ImportRule::RetroactiveApply.new(user: @user)
    service.apply

    revenue_transaction.reload
    assert_equal new_revenue, revenue_transaction.src_account
    assert_equal @bank_account, revenue_transaction.dest_account
  end

  test "apply moves a refund off its expense account by its source side" do
    refund = create_sourced_transaction(
      user: @user, src_account: @original_expense, dest_account: @bank_account,
      amount_minor: 662, currency: @currency, description: "GROCERY STORE REFUND",
      transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_two)
    )

    ImportRule::RetroactiveApply.new(user: @user, rule: @rule).apply

    refund.reload
    assert_equal @new_expense, refund.src_account
    assert_equal @bank_account, refund.dest_account
  end

  test "apply returns zero when no changes needed" do
    @imported_transaction.update!(dest_account: @new_expense)

    service = ImportRule::RetroactiveApply.new(user: @user)
    count = service.apply

    assert_equal 0, count
  end

  test "highest priority rule wins" do
    low_priority_account = Account.create!(user: @user, name: "Low Priority", kind: :expense, currency: @currency)
    ImportRule.create!(
      user: @user,
      account: low_priority_account,
      match_pattern: "GROCERY",
      match_type: :starts_with,
      priority: 1
    )

    service = ImportRule::RetroactiveApply.new(user: @user)
    changes = service.preview

    matching = changes.find { |c| c.transaction.id == @imported_transaction.id }
    assert_not_nil matching
    assert_equal @new_expense, matching.new_account
  end

  test "per-rule preview only considers the given rule" do
    other_expense = Account.create!(user: @user, name: "Other Category", kind: :expense, currency: @currency)
    other_rule = ImportRule.create!(
      user: @user,
      account: other_expense,
      match_pattern: "SOMETHING ELSE",
      match_type: :contains,
      priority: 0
    )

    service = ImportRule::RetroactiveApply.new(user: @user, rule: other_rule)
    changes = service.preview

    assert_not changes.any? { |c| c.transaction.id == @imported_transaction.id }
  end

  test "preview skips split child transactions" do
    @imported_transaction.update_columns(parent_transaction_id: @imported_transaction.id)

    service = ImportRule::RetroactiveApply.new(user: @user)
    changes = service.preview

    assert_not changes.any? { |c| c.transaction.id == @imported_transaction.id }
  end

  test "apply populates errors on ActiveRecord failure" do
    service = ImportRule::RetroactiveApply.new(user: @user)
    service.preview

    # Sabotage a change to trigger a validation error
    service.changes.each do |change|
      change.new_account = change.transaction.src_account
    end

    count = service.apply
    assert_equal 0, count
    assert service.errors.any?
  end

  test "per-rule preview finds matching transactions for the given rule" do
    service = ImportRule::RetroactiveApply.new(user: @user, rule: @rule)
    changes = service.preview

    matching = changes.find { |c| c.transaction.id == @imported_transaction.id }
    assert_not_nil matching
    assert_equal @new_expense, matching.new_account
  end

  # --- Balance sheet rules with auto-merge ---

  test "preview includes merge candidate for balance sheet rule" do
    savings = Account.create!(user: @user, name: "Savings", kind: :asset, currency: @currency)
    bs_rule = ImportRule.create!(user: @user, account: savings, match_pattern: "TRANSFER", match_type: :contains, priority: 20)

    transfer_out = create_sourced_transaction(
      user: @user, src_account: @bank_account, dest_account: @original_expense,
      amount_minor: 5000, currency: @currency, description: "TRANSFER TO SAVINGS",
      transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_one)
    )

    # The other side of the transfer (from savings import)
    revenue = Account.create!(user: @user, name: "Transfer In", kind: :revenue, currency: @currency)
    other_side = create_sourced_transaction(
      user: @user, src_account: revenue, dest_account: savings,
      amount_minor: 5000, currency: @currency, description: "TRANSFER FROM CHECKING",
      transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_two)
    )

    service = ImportRule::RetroactiveApply.new(user: @user, rule: bs_rule)
    changes = service.preview

    matching = changes.find { |c| c.transaction.id == transfer_out.id }
    assert_not_nil matching
    assert_equal savings, matching.new_account
    assert_equal other_side, matching.merge_candidate
  end

  test "preview skips ambiguous balance sheet match with multiple candidates" do
    savings = Account.create!(user: @user, name: "Savings", kind: :asset, currency: @currency)
    bs_rule = ImportRule.create!(user: @user, account: savings, match_pattern: "TRANSFER", match_type: :contains, priority: 20)

    transfer_out = create_sourced_transaction(
      user: @user, src_account: @bank_account, dest_account: @original_expense,
      amount_minor: 5000, currency: @currency, description: "TRANSFER TO SAVINGS",
      transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_one)
    )

    # Two equal-amount counterparts on the savings (rule) account — can't tell which one
    # transfer_out pairs with, so AutoMerge would leave it untouched (#182). The preview must
    # not surface a reassignment that never resolves.
    revenue = Account.create!(user: @user, name: "Transfer In", kind: :revenue, currency: @currency)
    Transaction.create!(
      user: @user, src_account: revenue, dest_account: savings,
      amount_minor: 5000, currency: @currency, description: "TRANSFER FROM CHECKING 1",
      transacted_at: 1.day.ago
    )
    Transaction.create!(
      user: @user, src_account: revenue, dest_account: savings,
      amount_minor: 5000, currency: @currency, description: "TRANSFER FROM CHECKING 2",
      transacted_at: 1.day.ago
    )

    service = ImportRule::RetroactiveApply.new(user: @user, rule: bs_rule)
    changes = service.preview

    assert_nil changes.find { |c| c.transaction.id == transfer_out.id }
  end

  test "preview keeps balance sheet match when same-amount rows on the rule account are same-direction" do
    savings = Account.create!(user: @user, name: "Savings", kind: :asset, currency: @currency)
    bs_rule = ImportRule.create!(user: @user, account: savings, match_pattern: "TRANSFER", match_type: :contains, priority: 20)

    transfer_out = create_sourced_transaction(
      user: @user, src_account: @bank_account, dest_account: @original_expense,
      amount_minor: 5000, currency: @currency, description: "TRANSFER TO SAVINGS",
      transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_one)
    )

    # Two same-amount withdrawals FROM savings — same direction as transfer_out's bank side
    # (balance-sheet account on src), so not mergeable counterparts. They must not trigger the
    # ambiguity skip; the change stays actionable (AutoMerge falls back to reassignment).
    expense_b = Account.create!(user: @user, name: "B Expense", kind: :expense, currency: @currency)
    Transaction.create!(
      user: @user, src_account: savings, dest_account: expense_b,
      amount_minor: 5000, currency: @currency, description: "From savings 1",
      transacted_at: 1.day.ago
    )
    Transaction.create!(
      user: @user, src_account: savings, dest_account: expense_b,
      amount_minor: 5000, currency: @currency, description: "From savings 2",
      transacted_at: 1.day.ago
    )

    service = ImportRule::RetroactiveApply.new(user: @user, rule: bs_rule)
    matching = service.preview.find { |c| c.transaction.id == transfer_out.id }

    assert_not_nil matching
    assert_equal savings, matching.new_account
    assert_nil matching.merge_candidate
  end

  test "preview has nil merge candidate when no match exists for balance sheet rule" do
    savings = Account.create!(user: @user, name: "Savings", kind: :asset, currency: @currency)
    bs_rule = ImportRule.create!(user: @user, account: savings, match_pattern: "TRANSFER", match_type: :contains, priority: 20)

    transfer_out = create_sourced_transaction(
      user: @user, src_account: @bank_account, dest_account: @original_expense,
      amount_minor: 5000, currency: @currency, description: "TRANSFER TO SAVINGS",
      transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_one)
    )

    service = ImportRule::RetroactiveApply.new(user: @user, rule: bs_rule)
    changes = service.preview

    matching = changes.find { |c| c.transaction.id == transfer_out.id }
    assert_not_nil matching
    assert_nil matching.merge_candidate
  end

  test "apply uses auto-merge for balance sheet rule with merge candidate" do
    savings = Account.create!(user: @user, name: "Savings", kind: :asset, currency: @currency)
    ImportRule.create!(user: @user, account: savings, match_pattern: "TRANSFER", match_type: :contains, priority: 20)

    transfer_out = create_sourced_transaction(
      user: @user, src_account: @bank_account, dest_account: @original_expense,
      amount_minor: 5000, currency: @currency, description: "TRANSFER TO SAVINGS",
      transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_one)
    )

    revenue = Account.create!(user: @user, name: "Transfer In", kind: :revenue, currency: @currency)
    other_side = create_sourced_transaction(
      user: @user, src_account: revenue, dest_account: savings,
      amount_minor: 5000, currency: @currency, description: "TRANSFER FROM CHECKING",
      transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_two)
    )

    service = ImportRule::RetroactiveApply.new(user: @user)
    service.apply

    transfer_out.reload
    other_side.reload

    # Both originals should be zeroed and merged
    assert_equal 0, transfer_out.amount_minor
    assert_equal 0, other_side.amount_minor
    assert_not_nil transfer_out.merged_into_id
    assert_equal transfer_out.merged_into_id, other_side.merged_into_id

    # Merged transaction should be a transfer
    merged = Transaction.find(transfer_out.merged_into_id)
    assert_equal @bank_account, merged.src_account
    assert_equal savings, merged.dest_account
    assert_equal 5000, merged.amount_minor
  end

  test "apply falls back to account change for balance sheet rule without merge candidate" do
    savings = Account.create!(user: @user, name: "Savings", kind: :asset, currency: @currency)
    ImportRule.create!(user: @user, account: savings, match_pattern: "TRANSFER", match_type: :contains, priority: 20)

    transfer_out = create_sourced_transaction(
      user: @user, src_account: @bank_account, dest_account: @original_expense,
      amount_minor: 5000, currency: @currency, description: "TRANSFER TO SAVINGS",
      transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_one)
    )

    service = ImportRule::RetroactiveApply.new(user: @user)
    service.apply

    transfer_out.reload

    # No merge candidate — rule account applied directly
    assert_equal @bank_account, transfer_out.src_account
    assert_equal savings, transfer_out.dest_account
    assert_equal 5000, transfer_out.amount_minor
    assert_nil transfer_out.merged_into_id
  end

  test "preview shows exclude action for exclude rule" do
    @rule.destroy!
    exclude_rule = ImportRule.create!(
      user: @user, match_pattern: "GROCERY", match_type: :contains, exclude: true
    )

    service = ImportRule::RetroactiveApply.new(user: @user, rule: exclude_rule)
    changes = service.preview

    assert_equal 1, changes.size
    assert_equal :exclude, changes.first.action
    assert_nil changes.first.new_account
  end

  test "apply excludes transaction with exclude rule" do
    @rule.destroy!
    exclude_rule = ImportRule.create!(
      user: @user, match_pattern: "GROCERY", match_type: :contains, exclude: true
    )

    service = ImportRule::RetroactiveApply.new(user: @user, rule: exclude_rule)
    count = service.apply

    assert_equal 1, count
    assert @imported_transaction.reload.excluded?
  end

  test "apply skips already excluded transactions" do
    @rule.destroy!
    exclude_rule = ImportRule.create!(
      user: @user, match_pattern: "GROCERY", match_type: :contains, exclude: true
    )

    Transaction::Exclude.new(@imported_transaction, user: @user).call

    service = ImportRule::RetroactiveApply.new(user: @user, rule: exclude_rule)
    changes = service.preview
    assert_equal 0, changes.size
  end

  # --- CSV-sourced transactions ---
  #
  # CSV imports never create AccountSource records; their import side is the
  # Csv::Import's ledger account. These transactions used to be skipped entirely
  # because identify_counterpart only recognized aggregator-linked accounts, so
  # no rule (exclude or reassign) could ever match a CSV-imported transaction.

  test "preview matches CSV-sourced transaction for exclude rule" do
    csv_transaction = create_csv_sourced_transaction(
      counterpart: @original_expense,
      description: "Acme Wallet Account Hold for Open Authorization"
    )

    @rule.destroy!
    exclude_rule = ImportRule.create!(
      user: @user, match_pattern: "Acme Wallet Account Hold", match_type: :contains, exclude: true
    )

    service = ImportRule::RetroactiveApply.new(user: @user, rule: exclude_rule)
    changes = service.preview

    matching = changes.find { |c| c.transaction.id == csv_transaction.id }
    assert_not_nil matching, "expected the CSV-sourced transaction to match the exclude rule"
    assert_equal :exclude, matching.action
    assert_nil matching.new_account
  end

  test "apply excludes CSV-sourced transaction for exclude rule" do
    csv_transaction = create_csv_sourced_transaction(
      counterpart: @original_expense,
      description: "Acme Wallet Account Hold for Open Authorization"
    )

    @rule.destroy!
    exclude_rule = ImportRule.create!(
      user: @user, match_pattern: "Acme Wallet Account Hold", match_type: :contains, exclude: true
    )

    service = ImportRule::RetroactiveApply.new(user: @user, rule: exclude_rule)
    count = service.apply

    assert_equal 1, count
    assert csv_transaction.reload.excluded?
  end

  test "preview reassigns counterpart for CSV-sourced transaction" do
    csv_transaction = create_csv_sourced_transaction(
      counterpart: @original_expense,
      description: "GROCERY STORE #789"
    )

    service = ImportRule::RetroactiveApply.new(user: @user, rule: @rule)
    changes = service.preview

    matching = changes.find { |c| c.transaction.id == csv_transaction.id }
    assert_not_nil matching, "expected the CSV-sourced transaction to match the reassign rule"
    assert_equal @original_expense, matching.old_account
    assert_equal @new_expense, matching.new_account
    assert_equal :expense, matching.direction
  end

  test "skips wallet network fees and wallet transactions a rule would move into another currency" do
    btc = currencies(:btc)
    wallet_ledger_account = Account.create!(user: @user, name: "Cold storage", kind: :asset, currency: btc)
    AccountSource.create!(account: wallet_ledger_account, sourceable: blockchain_accounts(:xpub_wallet_btc))
    Blockchain::ImportTransactionsJob.perform_now(blockchain_account_id: blockchain_accounts(:xpub_wallet_btc).id)
    usd_fees = Account.create!(user: @user, name: "Bank fees", kind: :expense, currency: @currency)
    ImportRule.create!(user: @user, account: usd_fees, match_pattern: "fee", match_type: :contains, priority: 20)
    ImportRule.create!(user: @user, account: usd_fees, match_pattern: "Sent to", match_type: :starts_with, priority: 20)

    changes = ImportRule::RetroactiveApply.new(user: @user).preview
    changed = changes.map(&:transaction)

    assert_not_includes changed, blockchain_transactions(:sent_fee).ledger_transactions.sole
    assert_not_includes changed, blockchain_transactions(:sent).ledger_transactions.sole
  end

  test "still reassigns a wallet transaction to an account in its own currency" do
    btc = currencies(:btc)
    wallet_ledger_account = Account.create!(user: @user, name: "Cold storage", kind: :asset, currency: btc)
    AccountSource.create!(account: wallet_ledger_account, sourceable: blockchain_accounts(:xpub_wallet_btc))
    Blockchain::ImportTransactionsJob.perform_now(blockchain_account_id: blockchain_accounts(:xpub_wallet_btc).id)
    gifts = Account.create!(user: @user, name: "Gifts", kind: :expense, currency: btc)
    ImportRule.create!(user: @user, account: gifts, match_pattern: "Sent to", match_type: :starts_with, priority: 20)

    changes = ImportRule::RetroactiveApply.new(user: @user).preview

    assert_includes changes.map(&:transaction), blockchain_transactions(:sent).ledger_transactions.sole
  end

  private

    # Build a ledger transaction sourced from a CSV import, mirroring how
    # Csv::ImportTransactionsJob wires up the import account and its expense/
    # revenue counterpart. The import-side ledger account is deliberately NOT
    # aggregator-linked (no AccountSource), which is the case that exposed the
    # bug: only Csv::Transaction#account identifies it as the import side.
    def create_csv_sourced_transaction(counterpart:, description:)
      ledger_account = Account.create!(user: @user, name: "Acme Wallet", kind: :asset, currency: @currency)
      assert_empty ledger_account.account_sources, "CSV import account must not be aggregator-linked"

      import = Csv::Import.new(user: @user, account: ledger_account, state: "imported")
      import.file.attach(
        io: StringIO.new("date,amount\n2026-01-01,-50.00\n"),
        filename: "import.csv",
        content_type: "text/csv"
      )
      import.save!

      csv_transaction = Csv::Transaction.create!(
        import: import,
        row_index: 0,
        amount_minor: -5000,
        description: description,
        transacted_at: 1.day.ago
      )

      create_sourced_transaction(
        user: @user,
        src_account: ledger_account,
        dest_account: counterpart,
        amount_minor: 5000,
        currency: @currency,
        description: description,
        transacted_at: 1.day.ago,
        sourceable: csv_transaction
      )
    end
end
