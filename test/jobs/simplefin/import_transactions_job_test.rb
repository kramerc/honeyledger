require "test_helper"

class Simplefin::ImportTransactionsJobTest < ActiveJob::TestCase
  include Turbo::Streams::StreamName

  setup do
    @user = users(:one)
    @currency = currencies(:usd)

    # Clear any aggregator transactions that would be imported from fixtures (linked via Account.sourceable)
    linked_sf_ids = AccountSource.where(sourceable_type: "Simplefin::Account").pluck(:sourceable_id)
    Simplefin::Transaction.where(account_id: linked_sf_ids).destroy_all
  end

  test "imports expense transaction (negative amount)" do
    sf_account, bank_account = create_linked_simplefin_account

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_expense_1",
      amount: "-50.00",
      description: "Coffee Shop",
      posted: 2.days.ago,
      transacted_at: 2.days.ago,
      pending: false
    )

    assert_difference "Transaction.count", 1 do
      assert_difference "Account.count", 1 do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end

    transaction = sf_transaction.ledger_transactions.first
    assert_not_nil transaction
    assert_equal @user, transaction.user
    assert_equal bank_account, transaction.src_account
    assert_equal "Coffee Shop", transaction.dest_account.name
    assert_equal "expense", transaction.dest_account.kind
    assert_equal "Coffee Shop", transaction.description
    assert_equal 5000, transaction.amount_minor # Absolute value
    assert_equal @currency, transaction.currency
    assert_not_nil transaction.transacted_at
    assert_not_nil transaction.cleared_at
    assert_not_nil transaction.synced_at
    assert_includes sf_transaction.ledger_transactions, transaction
  end

  test "imports revenue transaction (positive amount)" do
    sf_account, bank_account = create_linked_simplefin_account

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_revenue_1",
      amount: "2500.00",
      description: "Salary Payment",
      posted: 3.days.ago,
      transacted_at: 3.days.ago,
      pending: false
    )

    assert_difference "Transaction.count", 1 do
      assert_difference "Account.count", 1 do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end

    transaction = sf_transaction.ledger_transactions.first
    assert_not_nil transaction
    assert_equal @user, transaction.user
    assert_equal bank_account, transaction.dest_account
    assert_equal "Salary Payment", transaction.src_account.name
    assert_equal "revenue", transaction.src_account.kind
    assert_equal "Salary Payment", transaction.description
    assert_equal 250000, transaction.amount_minor
    assert_equal @currency, transaction.currency
  end

  test "reuses existing expense account with same name" do
    sf_account, _ = create_linked_simplefin_account

    expense_account = Account.create!(
      user: @user,
      currency: @currency,
      name: "Grocery Store",
      kind: :expense
    )

    sf_transaction1 = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_1",
      amount: "-100.00",
      description: "Grocery Store",
      posted: 2.days.ago,
      transacted_at: 2.days.ago,
      pending: false
    )

    sf_transaction2 = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_2",
      amount: "-150.00",
      description: "Grocery Store",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    assert_difference "Transaction.count", 2 do
      assert_no_difference "Account.count" do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end

    transaction1 = sf_transaction1.ledger_transactions.first
    transaction2 = sf_transaction2.ledger_transactions.first

    assert_equal expense_account, transaction1.dest_account
    assert_equal expense_account, transaction2.dest_account
  end

  test "imports succeed when description differs only in case from existing expense account" do
    sf_account, _ = create_linked_simplefin_account

    existing_expense = Account.create!(user: @user, currency: @currency, name: "Sample Merchant", kind: :expense)

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_case_collision",
      amount: "-12.50",
      description: "SAMPLE MERCHANT",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    assert_difference "Transaction.count", 1 do
      assert_no_difference "Account.count" do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end

    transaction = sf_transaction.ledger_transactions.first
    assert_equal existing_expense, transaction.dest_account
  end

  test "updates existing transaction when SimpleFIN transaction is updated" do
    sf_account, _ = create_linked_simplefin_account

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_update",
      amount: "-75.00",
      description: "Original Description",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    transaction = sf_transaction.ledger_transactions.first
    original_synced_at = transaction.synced_at

    travel 2.seconds

    sf_transaction.update!(
      amount: "-85.00",
      synced_at: Time.current
    )

    assert_no_difference "Transaction.count" do
      assert_no_difference "Account.count" do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end

    transaction.reload
    assert_equal 8500, transaction.amount_minor
    assert transaction.synced_at > original_synced_at
  end

  test "canonical resync with drifted description does not create a new counterpart account" do
    sf_account, bank_account = create_linked_simplefin_account

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_drift",
      amount: "-50.00",
      description: "Coffee Shop",
      posted: 2.days.ago,
      transacted_at: 2.days.ago,
      pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    transaction = sf_transaction.ledger_transactions.first
    original_dest_account_id = transaction.dest_account_id
    original_description = transaction.description
    original_synced_at = transaction.synced_at

    travel 2.seconds

    sf_transaction.update!(
      description: "Coffee Shop - 100 Main St SOMECITY US - Card Ending In 0000",
      synced_at: Time.current
    )

    assert_no_difference "Transaction.count" do
      assert_no_difference "Account.count" do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end

    transaction.reload
    assert_equal bank_account, transaction.src_account
    assert_equal original_dest_account_id, transaction.dest_account_id
    assert_equal original_description, transaction.description
    assert transaction.synced_at > original_synced_at
  end

  test "canonical resync with drifted description preserves balance-sheet rule target" do
    sf_account, bank_account = create_linked_simplefin_account

    savings_account = Account.create!(user: @user, currency: @currency, name: "Savings", kind: :asset)
    ImportRule.create!(user: @user, account: savings_account, match_pattern: "TRANSFER TO SAVINGS", match_type: :contains)

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_drift_rule",
      amount: "-500.00",
      description: "TRANSFER TO SAVINGS",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    transaction = sf_transaction.ledger_transactions.first
    assert_equal bank_account, transaction.src_account
    assert_equal savings_account, transaction.dest_account

    travel 2.seconds

    sf_transaction.update!(
      description: "TRANSFER TO SAVINGS - REF 9999 - Card Ending In 0000",
      synced_at: Time.current
    )

    assert_no_difference "Account.count" do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    end

    transaction.reload
    assert_equal savings_account, transaction.dest_account
    assert_equal "TRANSFER TO SAVINGS", transaction.description
  end

  test "skips transactions without linked account" do
    unlinked_sf_account = Simplefin::Account.create!(
      connection: simplefin_connections(:one),
      remote_id: "acc_unlinked",
      name: "Unlinked Account",
      currency: "USD",
      balance: "500.00"
    )

    _sf_transaction = Simplefin::Transaction.create!(
      account: unlinked_sf_account,
      remote_id: "txn_unlinked",
      amount: "-25.00",
      description: "Should Be Skipped",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    assert_no_difference "Transaction.count" do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: unlinked_sf_account.id)
    end
  end

  test "handles transaction without posted date" do
    sf_account, _ = create_linked_simplefin_account

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_no_posted",
      amount: "-30.00",
      description: "No Posted Date",
      posted: nil,
      transacted_at: Time.current,
      pending: true
    )

    assert_difference "Transaction.count", 1 do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    end

    transaction = sf_transaction.ledger_transactions.first
    assert_not_nil transaction
    assert_not_nil transaction.transacted_at
    assert_nil transaction.cleared_at
  end

  test "only imports transactions that are new or updated since last sync" do
    sf_account, _ = create_linked_simplefin_account

    _sf_transaction_old = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_old",
      amount: "-50.00",
      description: "Old Transaction",
      posted: 5.days.ago,
      transacted_at: 5.days.ago,
      pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    sf_transaction_new = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_new",
      amount: "-30.00",
      description: "New Transaction",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    assert_difference "Transaction.count", 1 do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    end

    assert_not_nil sf_transaction_new.ledger_transactions.first
  end

  test "uses account rule to route expense transaction" do
    sf_account, _ = create_linked_simplefin_account

    grocery_account = Account.create!(user: @user, currency: @currency, name: "Groceries", kind: :expense)
    ImportRule.create!(user: @user, account: grocery_account, match_pattern: "WHOLEFDS", match_type: :contains)

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_rule_expense",
      amount: "-45.00",
      description: "WHOLEFDS MKT #10234",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    assert_difference "Transaction.count", 1 do
      assert_no_difference "Account.count" do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end

    transaction = sf_transaction.ledger_transactions.first
    assert_equal grocery_account, transaction.dest_account
  end

  test "uses account rule to route revenue transaction" do
    sf_account, _ = create_linked_simplefin_account

    salary_account = Account.create!(user: @user, currency: @currency, name: "Salary", kind: :revenue)
    ImportRule.create!(user: @user, account: salary_account, match_pattern: "ACME CORP", match_type: :starts_with)

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_rule_revenue",
      amount: "3000.00",
      description: "ACME CORP PAYROLL",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    assert_difference "Transaction.count", 1 do
      assert_no_difference "Account.count" do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end

    transaction = sf_transaction.ledger_transactions.first
    assert_equal salary_account, transaction.src_account
  end

  test "expense rule matches revenue transaction for refunds" do
    sf_account, bank_account = create_linked_simplefin_account

    expense_account = Account.create!(user: @user, currency: @currency, name: "Shopping", kind: :expense)
    ImportRule.create!(user: @user, account: expense_account, match_pattern: "AMZN", match_type: :contains)

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_rule_refund",
      amount: "100.00",
      description: "AMZN REFUND",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    assert_difference "Transaction.count", 1 do
      assert_no_difference "Account.count" do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end

    transaction = sf_transaction.ledger_transactions.first
    assert_equal expense_account, transaction.src_account
    assert_equal bank_account, transaction.dest_account
  end

  test "rule with asset account creates transfer for negative transaction" do
    sf_account, bank_account = create_linked_simplefin_account

    savings_account = Account.create!(user: @user, currency: @currency, name: "Savings", kind: :asset)
    ImportRule.create!(user: @user, account: savings_account, match_pattern: "TRANSFER TO SAVINGS", match_type: :contains)

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_rule_transfer_out",
      amount: "-500.00",
      description: "TRANSFER TO SAVINGS",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    assert_difference "Transaction.count", 1 do
      assert_difference "Account.count", 1 do # Default expense account created before rule applied
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end

    transaction = sf_transaction.ledger_transactions.first
    assert_equal bank_account, transaction.src_account
    assert_equal savings_account, transaction.dest_account
  end

  test "rule with liability account creates transfer for positive transaction" do
    sf_account, bank_account = create_linked_simplefin_account

    credit_card = Account.create!(user: @user, currency: @currency, name: "Credit Card", kind: :liability)
    ImportRule.create!(user: @user, account: credit_card, match_pattern: "CC PAYMENT", match_type: :contains)

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_rule_transfer_in",
      amount: "200.00",
      description: "CC PAYMENT RECEIVED",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    assert_difference "Transaction.count", 1 do
      assert_difference "Account.count", 1 do # Default revenue account created before rule applied
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end

    transaction = sf_transaction.ledger_transactions.first
    assert_equal credit_card, transaction.src_account
    assert_equal bank_account, transaction.dest_account
  end

  test "rule with revenue account creates clawback for negative transaction" do
    sf_account, bank_account = create_linked_simplefin_account

    salary_account = Account.create!(user: @user, currency: @currency, name: "Salary", kind: :revenue)
    ImportRule.create!(user: @user, account: salary_account, match_pattern: "EMPLOYER", match_type: :contains)

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_rule_clawback",
      amount: "-150.00",
      description: "EMPLOYER CLAWBACK",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    assert_difference "Transaction.count", 1 do
      assert_no_difference "Account.count" do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end

    transaction = sf_transaction.ledger_transactions.first
    assert_equal bank_account, transaction.src_account
    assert_equal salary_account, transaction.dest_account
  end

  test "higher priority rule wins when multiple match" do
    sf_account, _ = create_linked_simplefin_account

    general_account = Account.create!(user: @user, currency: @currency, name: "General Shopping", kind: :expense)
    specific_account = Account.create!(user: @user, currency: @currency, name: "Amazon", kind: :expense)

    ImportRule.create!(user: @user, account: general_account, match_pattern: "AMZN", match_type: :contains, priority: 0)
    ImportRule.create!(user: @user, account: specific_account, match_pattern: "AMZN*", match_type: :starts_with, priority: 10)

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_rule_priority",
      amount: "-25.00",
      description: "AMZN* Order 12345",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    transaction = sf_transaction.ledger_transactions.first
    assert_equal specific_account, transaction.dest_account
  end

  test "auto-merges when import rule matches balance sheet account and duplicate exists" do
    sf_account_a, bank_a = create_linked_simplefin_account(remote_id: "acc_a", name: "Bank A")
    sf_account_b, bank_b = create_linked_simplefin_account(remote_id: "acc_b", name: "Bank B")

    # Import from bank_b first (no rule) — creates revenue → bank_b
    Simplefin::Transaction.create!(
      account: sf_account_b,
      remote_id: "txn_dup",
      amount: "500.00",
      description: "TRANSFER FROM A",
      posted: 2.days.ago,
      transacted_at: 2.days.ago,
      pending: false
    )
    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account_b.id)

    # Create import rule mapping "TRANSFER TO B" to bank_b (asset)
    ImportRule.create!(user: @user, account: bank_b, match_pattern: "TRANSFER TO B", match_type: :contains)

    # Import from bank_a (BS rule) — creates expense first, then auto-merge finds the
    # revenue→bank_b duplicate and merges both into a bank_a→bank_b transfer
    Simplefin::Transaction.create!(
      account: sf_account_a,
      remote_id: "txn_transfer",
      amount: "-500.00",
      description: "TRANSFER TO B",
      posted: 2.days.ago,
      transacted_at: 2.days.ago,
      pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account_a.id)

    # Both originals should be zeroed and merged via Transaction::Merge
    unmerged = @user.transactions.unmerged.where(amount_minor: 50000)
    assert_equal 1, unmerged.count

    merged = unmerged.first
    assert_equal bank_a, merged.src_account
    assert_equal bank_b, merged.dest_account
    assert_equal 50000, merged.amount_minor
    assert_empty merged.transaction_sources # Merge result has no source rows
  end

  test "skips excluded transactions during reimport" do
    sf_account, _ = create_linked_simplefin_account

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_excluded",
      amount: "-50.00",
      description: "Excluded Transaction",
      posted: 2.days.ago,
      transacted_at: 2.days.ago,
      pending: false
    )

    # First import
    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    transaction = sf_transaction.ledger_transactions.first
    assert_not_nil transaction

    # Exclude it
    Transaction::Exclude.new(transaction, user: @user).call
    original_synced_at = transaction.reload.synced_at

    # Update sf transaction to simulate refresh
    travel 2.seconds
    sf_transaction.update!(synced_at: Time.current)

    # Reimport should skip excluded transaction
    assert_no_difference "Transaction.count" do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    end

    # synced_at should not have changed
    assert_equal original_synced_at, transaction.reload.synced_at
  end

  test "exclude rule auto-excludes imported transaction" do
    sf_account, _ = create_linked_simplefin_account

    ImportRule.create!(user: @user, match_pattern: "SPAM", match_type: :contains, exclude: true)

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_auto_exclude",
      amount: "-10.00",
      description: "SPAM Transaction",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    assert_difference "Transaction.count", 1 do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    end

    transaction = sf_transaction.ledger_transactions.first
    assert transaction.excluded?
  end

  test "adopts an orphan ledger transaction when an institution is reconnected with new IDs" do
    original_simplefin_account, ledger_account = create_linked_simplefin_account(remote_id: "acc_original", name: "Reconnected Account")

    original_simplefin_transaction = Simplefin::Transaction.create!(
      account: original_simplefin_account,
      remote_id: "txn_original",
      amount: "-50.00",
      description: "Coffee Shop",
      posted: 2.days.ago,
      transacted_at: 2.days.ago,
      pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: original_simplefin_account.id)
    original_ledger_transaction = original_simplefin_transaction.ledger_transactions.first!
    coffee_account = original_ledger_transaction.dest_account

    # Simulate the institution being disconnected and reconnected on simplefin.org:
    # - Original Simplefin::Account stays in DB but is unlinked from the ledger account.
    # - A brand-new Simplefin::Account row appears under the same connection with a new
    #   remote_id, plus a new Simplefin::Transaction row for the same real-world transaction.
    ledger_account.account_sources.destroy_all

    reissued_simplefin_account = Simplefin::Account.create!(
      connection: original_simplefin_account.connection,
      remote_id: "acc_reissued",
      name: original_simplefin_account.name,
      currency: original_simplefin_account.currency,
      balance: original_simplefin_account.balance
    )

    reissued_simplefin_transaction = Simplefin::Transaction.create!(
      account: reissued_simplefin_account,
      remote_id: "txn_reissued",
      amount: original_simplefin_transaction.amount,
      description: original_simplefin_transaction.description,
      posted: original_simplefin_transaction.posted,
      transacted_at: original_simplefin_transaction.transacted_at,
      pending: false
    )

    ledger_account.account_sources.create!(sourceable: reissued_simplefin_account)

    assert_no_difference -> { Transaction.unmerged.where("src_account_id = :id OR dest_account_id = :id", id: ledger_account.id).count } do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: reissued_simplefin_account.id)
    end

    original_ledger_transaction.reload
    assert_includes original_ledger_transaction.transaction_sources.map(&:sourceable), reissued_simplefin_transaction
    assert_equal coffee_account, original_ledger_transaction.dest_account
    assert_nil reissued_simplefin_transaction.ledger_transactions.where.not(id: original_ledger_transaction.id).first
  end

  test "does not adopt a same-amount-same-day transaction whose source is on a still-linked aggregator account" do
    sf_account_a, ledger_a = create_linked_simplefin_account(remote_id: "acc_concurrent_a", name: "Concurrent A")
    sf_account_b, ledger_b = create_linked_simplefin_account(remote_id: "acc_concurrent_b", name: "Concurrent B")

    Simplefin::Transaction.create!(
      account: sf_account_a,
      remote_id: "txn_a",
      amount: "-25.00",
      description: "ATM Withdrawal",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )
    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account_a.id)
    transactions_on_a_before = Transaction.where("src_account_id = :id OR dest_account_id = :id", id: ledger_a.id).count

    # An entirely separate, currently-linked SimpleFIN account imports a transaction with
    # the same amount, day, and description. It must NOT adopt the existing ledger row on
    # ledger_a — that row's sourceable is on a still-linked account.
    sf_transaction_b = Simplefin::Transaction.create!(
      account: sf_account_b,
      remote_id: "txn_b",
      amount: "-25.00",
      description: "ATM Withdrawal",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account_b.id)

    # The new import lands on ledger_b as expected, leaving ledger_a's transaction untouched.
    new_ledger_transaction = sf_transaction_b.ledger_transactions.first
    assert_not_nil new_ledger_transaction
    assert_includes [ new_ledger_transaction.src_account, new_ledger_transaction.dest_account ], ledger_b
    assert_equal transactions_on_a_before, Transaction.where("src_account_id = :id OR dest_account_id = :id", id: ledger_a.id).count
  end

  test "falls back to exact name match when no rule matches" do
    sf_account, _ = create_linked_simplefin_account

    ImportRule.create!(user: @user, account: accounts(:expense_account), match_pattern: "NOMATCH", match_type: :exact)

    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "txn_no_rule",
      amount: "-30.00",
      description: "Random Store",
      posted: 1.day.ago,
      transacted_at: 1.day.ago,
      pending: false
    )

    assert_difference "Transaction.count", 1 do
      assert_difference "Account.count", 1 do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end

    transaction = sf_transaction.ledger_transactions.first
    assert_equal "Random Store", transaction.dest_account.name
  end

  test "aggregates sidebar broadcasts to one per affected account regardless of row count" do
    sf_account, bank_account = create_linked_simplefin_account

    expense_account = Account.create!(user: @user, currency: @currency, name: "Coffee", kind: :expense)

    3.times do |i|
      Simplefin::Transaction.create!(
        account: sf_account,
        remote_id: "txn_agg_#{i}",
        amount: "-#{i + 1}.00",
        description: "Coffee",
        posted: i.days.ago,
        transacted_at: i.days.ago,
        pending: false
      )
    end

    streams = capture_turbo_stream_broadcasts([ @user, :sidebar ]) do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    end

    targets = streams.select { |s| s["action"] == "update" }.map { |s| s["target"] }
    # The expense account's balance moved too, but it is not listed in the sidebar.
    assert_equal [ ActionView::RecordIdentifier.dom_id(bank_account, :sidebar_link) ], targets
    refute_includes targets, ActionView::RecordIdentifier.dom_id(expense_account, :sidebar_link)
  end

  test "broadcasts nothing when there are no aggregator transactions to import" do
    sf_account, _ = create_linked_simplefin_account

    streams = capture_turbo_stream_broadcasts([ @user, :sidebar ]) do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    end

    assert_empty streams
  end

  test "auto-merge broadcasts include counterparty accounts from merged candidates" do
    sf_account_a, bank_a = create_linked_simplefin_account(remote_id: "acc_broadcast_a", name: "Bank A")
    sf_account_b, bank_b = create_linked_simplefin_account(remote_id: "acc_broadcast_b", name: "Bank B")

    # First import from bank_b: creates a revenue -> bank_b transaction; revenue account is
    # auto-created here and will be affected again when Merge zeroes out the candidate.
    Simplefin::Transaction.create!(
      account: sf_account_b,
      remote_id: "broadcast_dup",
      amount: "500.00",
      description: "TRANSFER FROM A",
      posted: 2.days.ago,
      transacted_at: 2.days.ago,
      pending: false
    )
    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account_b.id)
    revenue_counterparty = @user.accounts.find_by!(name: "TRANSFER FROM A", kind: :revenue)

    # Rule maps TRANSFER TO B -> bank_b, so auto-merge kicks in on the bank_a import.
    ImportRule.create!(user: @user, account: bank_b, match_pattern: "TRANSFER TO B", match_type: :contains)

    Simplefin::Transaction.create!(
      account: sf_account_a,
      remote_id: "broadcast_transfer",
      amount: "-500.00",
      description: "TRANSFER TO B",
      posted: 2.days.ago,
      transacted_at: 2.days.ago,
      pending: false
    )

    streams = capture_turbo_stream_broadcasts([ @user, :sidebar ]) do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account_a.id)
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

  test "adopts a stale Lunchflow orphan when its description is a prefix of an importing Simplefin description" do
    full_description = "Long aggregator description that exceeds thirty-two characters by quite a lot"
    truncated_description = full_description[0, 32]

    bank_account = Account.create!(
      user: @user, currency: @currency, name: "Cross-aggregator Checking", kind: :asset
    )

    stale_lf_account = Lunchflow::Account.create!(
      connection: lunchflow_connections(:one),
      remote_id: 7777,
      name: "Old LF Checking",
      institution_name: "Test Bank",
      provider: "finicity",
      currency: "USD",
      status: "DISCONNECTED",
      balance: "1000.00"
    )
    stale_lf_transaction = Lunchflow::Transaction.create!(
      account: stale_lf_account,
      remote_id: "stale_lf_truncated",
      amount: "-500.00",
      currency: "USD",
      description: "",
      merchant: truncated_description,
      pending: false,
      date: 2.days.ago.to_date
    )
    expense_account = Account.create!(
      user: @user, currency: @currency, name: truncated_description, kind: :expense
    )
    original_ledger_transaction = create_sourced_transaction(
      user: @user, src_account: bank_account, dest_account: expense_account,
      amount_minor: 50000, currency: @currency, description: truncated_description,
      transacted_at: 2.days.ago, sourceable: stale_lf_transaction, synced_at: 2.days.ago
    )

    # User now relinks the same ledger account to a fresh SimpleFIN account whose history
    # overlaps with the stale Lunch Flow data. The SimpleFIN description for this transaction
    # is the un-truncated form of the Lunch Flow merchant text.
    new_sf_account = Simplefin::Account.create!(
      connection: simplefin_connections(:one),
      remote_id: "acc_after_relink",
      name: "Cross-aggregator Checking",
      currency: "USD",
      balance: "1000.00"
    )
    bank_account.account_sources.create!(sourceable: new_sf_account)
    new_sf_transaction = Simplefin::Transaction.create!(
      account: new_sf_account,
      remote_id: "txn_full_desc",
      amount: "-500.00",
      description: full_description,
      posted: 2.days.ago,
      transacted_at: 2.days.ago,
      pending: false
    )

    assert_no_difference -> {
      Transaction.unmerged.where("src_account_id = :id OR dest_account_id = :id", id: bank_account.id).count
    } do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: new_sf_account.id)
    end

    original_ledger_transaction.reload
    assert_includes original_ledger_transaction.transaction_sources.map(&:sourceable), new_sf_transaction
    assert_equal expense_account, original_ledger_transaction.dest_account
    assert_equal truncated_description, original_ledger_transaction.description, "user-facing description should be preserved on the adopted row"
  end

  test "appends a SimpleFIN source to a ledger transaction already canonical from Lunch Flow without overwriting fields" do
    sf_account, bank_account = create_linked_simplefin_account(remote_id: "acc_cross", name: "Cross Aggregator")

    lunchflow_account = Lunchflow::Account.create!(
      connection: lunchflow_connections(:one),
      remote_id: 7777,
      name: "Cross Aggregator",
      institution_name: "Test Bank",
      provider: "finicity",
      currency: "USD",
      status: "ACTIVE",
      balance: "1000.00"
    )
    bank_account.account_sources.create!(sourceable: lunchflow_account)
    canonical_lf_transaction = Lunchflow::Transaction.create!(
      account: lunchflow_account,
      remote_id: "lf_canonical",
      amount: "-42.00",
      currency: "USD",
      description: "Original LF description",
      merchant: "Original LF Merchant",
      pending: false,
      date: 2.days.ago.to_date
    )
    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lunchflow_account.id)
    canonical_ledger_transaction = canonical_lf_transaction.ledger_transactions.first!

    # SimpleFIN later imports the same real-world transaction with a different
    # description. Reconcile should attach SimpleFIN as a secondary source and
    # leave the canonical fields owned by Lunch Flow untouched.
    secondary_sf_transaction = Simplefin::Transaction.create!(
      account: sf_account,
      remote_id: "sf_secondary",
      amount: "-42.00",
      description: "Original LF Merchant — extra detail",
      posted: 2.days.ago,
      transacted_at: 2.days.ago,
      pending: false
    )

    assert_no_difference "Transaction.count" do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    end

    canonical_ledger_transaction.reload
    sources = canonical_ledger_transaction.transaction_sources.map(&:sourceable)
    assert_includes sources, canonical_lf_transaction
    assert_includes sources, secondary_sf_transaction
    assert_equal "Original LF Merchant", canonical_ledger_transaction.description, "first writer's description must remain canonical"
  end

  test "attaches a padded SimpleFIN description to a single-spaced Lunch Flow merchant (#401)" do
    simplefin_account, bank_account = create_linked_simplefin_account(remote_id: "acc_padded", name: "Padded Card")

    lunchflow_account = Lunchflow::Account.create!(
      connection: lunchflow_connections(:one),
      remote_id: 5555,
      name: "Padded Card",
      institution_name: "Test Bank",
      provider: "finicity",
      currency: "USD",
      status: "ACTIVE",
      balance: "1000.00"
    )
    bank_account.account_sources.create!(sourceable: lunchflow_account)
    lunchflow_transaction = Lunchflow::Transaction.create!(
      account: lunchflow_account,
      remote_id: "lf_single_spaced",
      amount: "-18.50",
      currency: "USD",
      description: "",
      merchant: "SAMPLE VENDOR.COM SAMPLE VENDOR.COM OR SAMPLE",
      pending: false,
      date: 2.days.ago.to_date
    )
    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lunchflow_account.id)
    canonical_ledger_transaction = lunchflow_transaction.ledger_transactions.first!

    padded_simplefin_transaction = Simplefin::Transaction.create!(
      account: simplefin_account,
      remote_id: "sf_padded",
      amount: "-18.50",
      description: "SAMPLE VENDOR.COM      SAMPLE VENDOR.COM   OR SAMPLE",
      posted: 2.days.ago,
      transacted_at: 2.days.ago,
      pending: false
    )

    assert_no_difference "Transaction.count" do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: simplefin_account.id)
    end

    canonical_ledger_transaction.reload
    assert_includes canonical_ledger_transaction.transaction_sources.map(&:sourceable), padded_simplefin_transaction
    assert_equal "SAMPLE VENDOR.COM SAMPLE VENDOR.COM OR SAMPLE", canonical_ledger_transaction.description,
      "first writer's description must remain canonical"
  end

  test "bumps the ledger transaction's synced_at when re-encountering a secondary SimpleFIN source" do
    # Set up: bank account linked to both Lunch Flow (canonical) and SimpleFIN.
    sf_account, bank_account = create_linked_simplefin_account(remote_id: "acc_secondary_sync", name: "Secondary Sync Bank")
    lunchflow_account = Lunchflow::Account.create!(
      connection: lunchflow_connections(:one),
      remote_id: 9990, name: "Secondary Sync Bank",
      institution_name: "Test Bank", provider: "finicity",
      currency: "USD", status: "ACTIVE", balance: "1000.00"
    )
    bank_account.account_sources.create!(sourceable: lunchflow_account)
    lunchflow_transaction = Lunchflow::Transaction.create!(
      account: lunchflow_account, remote_id: "lf_seq", amount: "-30.00",
      currency: "USD", description: "Coffee", pending: false, date: 2.days.ago.to_date
    )
    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lunchflow_account.id)
    ledger = lunchflow_transaction.ledger_transactions.first!

    # SimpleFIN imports the same real-world transaction; Reconcile attaches it as secondary.
    simplefin_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_secondary_sync", amount: "-30.00",
      description: "Coffee", posted: 2.days.ago, transacted_at: 2.days.ago, pending: false
    )
    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    ledger.reload
    secondary_synced_at = ledger.synced_at

    # Aggregator side gets a fresh refresh — simplefin_transaction.synced_at advances past the
    # ledger.synced_at the secondary-source path just stamped.
    travel 2.seconds
    simplefin_transaction.update!(synced_at: Time.current)

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    ledger.reload
    assert_operator ledger.synced_at, :>, secondary_synced_at,
      "ledger.synced_at must advance so the outer query stops re-matching this secondary source"
  end

  test "a secondary SimpleFIN source does not stamp past a canonical change still awaiting import" do
    sf_account, bank_account = create_linked_simplefin_account(remote_id: "acc_secondary_pending", name: "Secondary Pending Bank")
    lunchflow_account = Lunchflow::Account.create!(
      connection: lunchflow_connections(:one),
      remote_id: 9991, name: "Secondary Pending Bank",
      institution_name: "Test Bank", provider: "finicity",
      currency: "USD", status: "ACTIVE", balance: "1000.00"
    )
    bank_account.account_sources.create!(sourceable: lunchflow_account)
    lunchflow_transaction = Lunchflow::Transaction.create!(
      account: lunchflow_account, remote_id: "lf_pending", amount: "-30.00",
      currency: "USD", description: "Coffee", pending: false, date: 2.days.ago.to_date
    )
    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lunchflow_account.id)
    ledger = lunchflow_transaction.ledger_transactions.first!
    simplefin_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_secondary_pending", amount: "-30.00",
      description: "Coffee", posted: 2.days.ago, transacted_at: 2.days.ago, pending: false
    )
    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    synced_before = ledger.reload.synced_at

    # The canonical Lunch Flow row changes, then the secondary SimpleFIN row changes
    # too, and SimpleFIN's import happens to run before Lunch Flow's.
    travel 2.seconds
    lunchflow_transaction.update!(amount: "-35.00", synced_at: Time.current)
    travel 2.seconds
    simplefin_transaction.update!(synced_at: Time.current)
    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    assert_equal synced_before, ledger.reload.synced_at,
      "the secondary stamp must not hide the canonical change from its own import"

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lunchflow_account.id)
    assert_equal 3500, ledger.reload.amount_minor
  end

  test "a first-time Reconcile attach does not stamp past a canonical change still awaiting import" do
    sf_account, bank_account = create_linked_simplefin_account(remote_id: "acc_reconcile_pending", name: "Reconcile Pending Bank")
    lunchflow_account = Lunchflow::Account.create!(
      connection: lunchflow_connections(:one),
      remote_id: 9992, name: "Reconcile Pending Bank",
      institution_name: "Test Bank", provider: "finicity",
      currency: "USD", status: "ACTIVE", balance: "1000.00"
    )
    bank_account.account_sources.create!(sourceable: lunchflow_account)
    lunchflow_transaction = Lunchflow::Transaction.create!(
      account: lunchflow_account, remote_id: "lf_reconcile_pending", amount: "-30.00",
      currency: "USD", description: "Coffee", pending: false, date: 2.days.ago.to_date
    )
    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lunchflow_account.id)
    ledger = lunchflow_transaction.ledger_transactions.first!
    synced_before = ledger.reload.synced_at

    # The canonical Lunch Flow row changes, then SimpleFIN first reports the same
    # transaction at the old amount, and its import runs before Lunch Flow's.
    travel 2.seconds
    lunchflow_transaction.update!(amount: "-35.00", synced_at: Time.current)
    travel 2.seconds
    simplefin_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_reconcile_pending", amount: "-30.00",
      description: "Coffee", posted: 2.days.ago, transacted_at: 2.days.ago, pending: false,
      synced_at: Time.current
    )
    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    assert_includes ledger.reload.transaction_sources.map(&:sourceable), simplefin_transaction
    assert_equal synced_before, ledger.synced_at,
      "the first-time attach must not hide the canonical change from its own import"

    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lunchflow_account.id)
    assert_equal 3500, ledger.reload.amount_minor
  end

  test "a Reconcile attach to a sourceless manual transaction stamps it with the source version" do
    sf_account, bank_account = create_linked_simplefin_account(remote_id: "acc_manual_stamp", name: "Manual Stamp Bank")
    expense = Account.create!(user: @user, name: "Coffee", kind: :expense, currency: @currency)
    manual = Transaction.create!(
      user: @user, src_account: bank_account, dest_account: expense,
      amount_minor: 1000, currency: @currency, description: "Coffee", transacted_at: 1.day.ago
    )
    simplefin_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_manual_stamp", amount: "-10.00",
      description: "Coffee", posted: 1.day.ago, transacted_at: 1.day.ago, pending: false,
      synced_at: Time.current
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    assert_equal simplefin_transaction.reload.synced_at, manual.reload.synced_at
  end

  test "rolls back the iteration when TransactionSource::Attach hits a concurrent-job race" do
    sf_account, _ = create_linked_simplefin_account(remote_id: "acc_race", name: "Race Bank")
    Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_race", amount: "-10.00",
      description: "Coffee", posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    assert_no_difference "Transaction.count" do
      TransactionSource::Attach.stub :call, ->(*) { raise TransactionSource::Attach::MismatchedTransaction, "race" } do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end
  end

  test "skips the row when the Reconcile-match attach hits a concurrent-job race" do
    sf_account, bank_account = create_linked_simplefin_account(remote_id: "acc_reconcile_race", name: "Reconcile Race Bank")
    expense = Account.create!(user: @user, name: "Coffee", kind: :expense, currency: @currency)

    # Manual-entry ledger transaction that the incoming simplefin_transaction will match via Reconcile.
    Transaction.create!(
      user: @user, src_account: bank_account, dest_account: expense,
      amount_minor: 1000, currency: @currency, description: "Coffee",
      transacted_at: 1.day.ago
    )
    Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_reconcile_race", amount: "-10.00",
      description: "Coffee", posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    # Reconcile.call returns the manual-entry txn, then Attach raises (simulating
    # a parallel job that already wrote the source row). The job must skip.
    assert_no_difference [ "Transaction.count", "TransactionSource.count" ] do
      TransactionSource::Attach.stub :call, ->(*) { raise TransactionSource::Attach::MismatchedTransaction, "race" } do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end
  end

  test "imports a charge without adopting an equal same-day refund orphan (#159)" do
    sf_account, ledger_account = create_linked_simplefin_account
    counterpart = Account.create!(user: @user, currency: @currency, name: "Coffee Shop", kind: :expense)
    same_at = 1.day.ago.beginning_of_day + 12.hours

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

    # The incoming SimpleFIN row is a charge (ledger on src). It must adopt the
    # matching-direction charge orphan only — the equal same-day refund must be
    # left untouched and no duplicate created.
    sf_charge = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "txn_charge",
      amount: "-50.00", description: "Coffee Shop",
      posted: same_at, transacted_at: same_at, pending: false
    )

    assert_no_difference "Transaction.count" do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    end

    assert_includes charge_orphan.reload.transaction_sources.map(&:sourceable), sf_charge
    assert_empty refund_orphan.reload.transaction_sources
  end

  test "adopts an existing Lunchflow-sourced ledger transaction when a Simplefin copy arrives a few days off (#158)" do
    sf_account, bank_account = create_linked_simplefin_account(remote_id: "acc_dual_lf", name: "Dual Aggregator Checking")

    # The same ledger account is also linked to a live Lunch Flow account.
    lf_account = Lunchflow::Account.create!(
      connection: lunchflow_connections(:one), remote_id: 4242,
      name: "Dual Aggregator Checking", institution_name: "Test Bank",
      provider: "finicity", currency: "USD", status: "ACTIVE", balance: "1000.00"
    )
    bank_account.account_sources.create!(sourceable: lf_account)

    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "lf_dual", amount: "-40.03",
      currency: "USD", description: "Merchant X", pending: false, date: "2026-04-21"
    )
    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    original = lf_transaction.ledger_transactions.first!

    # SimpleFIN reports the same charge two days later (auth vs post skew).
    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_dual", amount: "-40.03",
      description: "Merchant X",
      posted: Time.zone.parse("2026-04-23 12:00:00"),
      transacted_at: Time.zone.parse("2026-04-23 12:00:00"), pending: false
    )

    assert_no_difference -> { Transaction.count } do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    end

    original.reload
    assert_includes original.transaction_sources.map(&:sourceable), sf_transaction,
      "the off-by-two-day SimpleFIN copy should attach to the existing Lunch Flow row"
  end

  test "flips an inbound transfer that the feed signed negative onto the destination side (#222)" do
    sf_account, bank_account = create_linked_simplefin_account(remote_id: "acc_inbound", name: "Inbound Checking")

    simplefin_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_inbound_negative", amount: "-38.26",
      description: "TRANSFERRED FROM ACCT ****0001",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    transaction = simplefin_transaction.ledger_transactions.sole
    assert_equal bank_account, transaction.dest_account,
      "money arriving cannot leave the receiving account"
    assert_equal "TRANSFERRED FROM ACCT ****0001", transaction.src_account.name
    assert_equal "revenue", transaction.src_account.kind
    assert_equal 3826, transaction.amount_minor
    assert_equal 3826, bank_account.reload.balance_minor
  end

  test "leaves a positive TRANSFERRED FROM row unchanged and unflagged (#222)" do
    sf_account, bank_account = create_linked_simplefin_account(remote_id: "acc_inbound_ok", name: "Correct Checking")

    simplefin_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_inbound_positive", amount: "38.26",
      description: "TRANSFERRED FROM ACCT ****0001",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    transaction = simplefin_transaction.ledger_transactions.sole
    assert_equal bank_account, transaction.dest_account
    assert_equal "revenue", transaction.src_account.kind
    assert_not simplefin_transaction.transaction_sources.sole.direction_overridden?,
      "a correctly-signed row needs no override, so the rule must stay quiet"
  end

  test "leaves a negative TRANSFERRED TO row on the source side (#222)" do
    sf_account, bank_account = create_linked_simplefin_account(remote_id: "acc_outbound", name: "Outbound Checking")

    simplefin_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_outbound", amount: "-38.26",
      description: "TRANSFERRED TO ACCT ****0002",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    transaction = simplefin_transaction.ledger_transactions.sole
    assert_equal bank_account, transaction.src_account
    assert_equal "expense", transaction.dest_account.kind
    assert_not simplefin_transaction.transaction_sources.sole.direction_overridden?
  end

  test "records direction_overridden on the source row only when the override fires (#222)" do
    sf_account, _bank_account = create_linked_simplefin_account(remote_id: "acc_audit", name: "Audit Checking")

    inbound_transfer = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_audit_inbound", amount: "-38.26",
      description: "TRANSFERRED FROM ACCT ****0001",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )
    ordinary_charge = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_audit_charge", amount: "-50.00",
      description: "Coffee Shop",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    assert inbound_transfer.transaction_sources.sole.direction_overridden?
    assert_not ordinary_charge.transaction_sources.sole.direction_overridden?
  end

  test "adopts the correctly-signed Lunch Flow leg instead of duplicating an inbound transfer (#222)" do
    sf_account, bank_account = create_linked_simplefin_account(remote_id: "acc_dual_inbound", name: "Dual Inbound Checking")

    # The same ledger account is also linked to a live Lunch Flow account, which
    # signs the receiving leg of the transfer correctly.
    lf_account = Lunchflow::Account.create!(
      connection: lunchflow_connections(:one), remote_id: 4343,
      name: "Dual Inbound Checking", institution_name: "Test Bank",
      provider: "finicity", currency: "USD", status: "ACTIVE", balance: "1000.00"
    )
    bank_account.account_sources.create!(sourceable: lf_account)

    lunchflow_transaction = Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "lf_dual_inbound", amount: "38.26",
      currency: "USD", description: "TRANSFERRED FROM ACCT ****0001",
      pending: false, date: "2026-04-21"
    )
    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    original = lunchflow_transaction.ledger_transactions.sole

    # SimpleFIN reports the same event with the receiving leg wrongly signed negative.
    simplefin_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_dual_inbound", amount: "-38.26",
      description: "TRANSFERRED FROM ACCT ****0001",
      posted: Time.zone.parse("2026-04-21 12:00:00"),
      transacted_at: Time.zone.parse("2026-04-21 12:00:00"), pending: false
    )

    assert_no_difference -> { Transaction.count } do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    end

    original.reload
    assert_includes original.transaction_sources.map(&:sourceable), simplefin_transaction,
      "the wrongly-signed SimpleFIN copy should reconcile onto the Lunch Flow row"
    assert_equal bank_account, original.dest_account
    assert_equal 3826, bank_account.reload.balance_minor,
      "without the override the duplicate points the other way and cancels the balance out"

    assert original.transaction_sources.find_by(sourceable: simplefin_transaction).direction_overridden?
    assert_not original.transaction_sources.find_by(sourceable: lunchflow_transaction).direction_overridden?
  end

  test "known limitation: a legitimately negative returned transfer is still flipped (#222 residual risk)" do
    sf_account, bank_account = create_linked_simplefin_account(remote_id: "acc_returned", name: "Returned Checking")

    # A reversed or returned transfer would legitimately debit the receiving account
    # while still being worded "TRANSFERRED FROM". No such wording appears in the
    # observed corpus, so the heuristic flips it — this test pins the accepted false
    # positive, and direction_overridden is what makes such rows findable. If a
    # reversal-wording exclusion is ever added, these assertions flip visibly.
    simplefin_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_returned", amount: "-38.26",
      description: "TRANSFERRED FROM ACCT ****0001 RETURNED",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    transaction = simplefin_transaction.ledger_transactions.sole
    assert_equal bank_account, transaction.dest_account
    assert simplefin_transaction.transaction_sources.sole.direction_overridden?
  end

  test "an overridden inbound leg and its outbound leg become mergeable into a transfer (#222)" do
    sf_account_a, bank_a = create_linked_simplefin_account(remote_id: "acc_leg_a", name: "Leg A Checking")
    sf_account_b, bank_b = create_linked_simplefin_account(remote_id: "acc_leg_b", name: "Leg B Checking")

    outbound = Simplefin::Transaction.create!(
      account: sf_account_a, remote_id: "sf_leg_a", amount: "-38.26",
      description: "TRANSFERRED TO ACCT ****0002",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )
    inbound = Simplefin::Transaction.create!(
      account: sf_account_b, remote_id: "sf_leg_b", amount: "-38.26",
      description: "TRANSFERRED FROM ACCT ****0001",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account_a.id)
    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account_b.id)

    leg_a = outbound.ledger_transactions.sole
    leg_b = inbound.ledger_transactions.sole

    # AutoMerge only absorbs balance-sheet-to-balance-sheet transfers, so neither
    # leg merges on its own — but with the direction corrected the pair is now one
    # balance-sheet src and one balance-sheet dest, which Merge requires. Before the
    # fix both legs sat on src and merging them was impossible.
    assert_nil leg_a.merged_into_id
    assert_nil leg_b.merged_into_id
    assert_equal bank_a, leg_a.src_account
    assert_equal bank_b, leg_b.dest_account

    assert Transaction::Merge.new(leg_a, leg_b, user: @user).call
    merged = leg_a.reload.merged_into || leg_b.reload.merged_into
    assert_equal bank_a, merged.src_account
    assert_equal bank_b, merged.dest_account
  end

  test "applies a balance sheet import rule on the correct side of an overridden inbound transfer (#222)" do
    _sf_account_a, bank_a = create_linked_simplefin_account(remote_id: "acc_rule_a", name: "Rule A Checking")
    sf_account_b, bank_b = create_linked_simplefin_account(remote_id: "acc_rule_b", name: "Rule B Checking")

    ImportRule.create!(user: @user, account: bank_a, match_pattern: "TRANSFERRED FROM", match_type: :contains)

    simplefin_transaction = Simplefin::Transaction.create!(
      account: sf_account_b, remote_id: "sf_rule_inbound", amount: "-38.26",
      description: "TRANSFERRED FROM ACCT ****0001",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account_b.id)

    transaction = simplefin_transaction.ledger_transactions.sole
    assert_equal bank_a, transaction.src_account
    assert_equal bank_b, transaction.dest_account
  end

  # The whole point of the suggestion: acting on it should leave the linked account
  # agreeing with the balance the bank reports. Before #227 the override made it
  # overshoot by twice the transfer, so this landed 40.00 high.
  test "an opening balance taken from the suggestion lands the linked account on the reported balance (#227)" do
    sf_account = Simplefin::Account.create!(
      connection: simplefin_connections(:one),
      remote_id: "acc_opening_balance",
      name: "SF Opening Balance Checking",
      currency: "USD",
      balance: "100.00",
      balance_date: Time.current
    )
    Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_ob_charge", amount: "-30.00",
      description: "Coffee Shop",
      posted: 2.days.ago, transacted_at: 2.days.ago, pending: false
    )
    Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_ob_inbound", amount: "-20.00",
      description: "TRANSFERRED FROM ACCT ****0001",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    # Exactly what AccountsController#new pre-fills the form with.
    suggestion = sf_account.suggested_opening_balance
    assert_equal 110.to_d, suggestion[:amount]

    bank_account = Account.create!(
      user: @user,
      currency: @currency,
      name: "Linked SF Opening Balance Checking",
      kind: :asset,
      opening_balance_amount: suggestion[:amount],
      opening_balance_transacted_at: suggestion[:transacted_at]
    )
    AccountSource.create!(account: bank_account, sourceable: sf_account)

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    assert_equal 10_000, bank_account.reload.balance_minor
  end

  test "reloads the user's connection pages once the import finishes" do
    sf_account, _bank_account = create_linked_simplefin_account
    stream = stream_name_from([ sf_account.connection.user, :connections ])

    perform_enqueued_jobs(only: Turbo::Streams::BroadcastStreamJob) do
      assert_broadcasts(stream, 1) do
        Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
      end
    end
  end

  test "books an inbound row as a refund against the matching expense account" do
    sf_account, bank_account = create_linked_simplefin_account
    expense_account = Account.create!(user: @user, currency: @currency, name: "Sample Store", kind: :expense)
    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "refund_1", amount: "6.62", description: "SAMPLE STORE",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    assert_no_difference "Account.count" do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    end

    transaction = sf_transaction.ledger_transactions.sole
    assert_equal expense_account, transaction.src_account
    assert_equal bank_account, transaction.dest_account
    assert_equal(-662, expense_account.reload.balance_minor)
    assert_equal 662, bank_account.reload.balance_minor
  end

  test "a rule naming a revenue account overrides the refund lookup" do
    sf_account, bank_account = create_linked_simplefin_account
    Account.create!(user: @user, currency: @currency, name: "Sample Store", kind: :expense)
    salary_account = Account.create!(user: @user, currency: @currency, name: "Salary", kind: :revenue)
    ImportRule.create!(user: @user, account: salary_account, match_pattern: "Sample Store", match_type: :exact)
    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "refund_rule", amount: "100.00", description: "Sample Store",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    assert_equal salary_account, sf_transaction.ledger_transactions.sole.src_account
  end

  test "an inbound row matching an expense account in another currency goes to a revenue account" do
    sf_account, bank_account = create_linked_simplefin_account
    expense_account = Account.create!(user: @user, currency: currencies(:eur), name: "Sample Store", kind: :expense)
    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "refund_currency", amount: "6.62", description: "Sample Store",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    transaction = sf_transaction.ledger_transactions.sole
    assert transaction.src_account.revenue?
    assert_equal @currency, transaction.src_account.currency
    assert_equal @currency, transaction.currency
    assert_equal 0, expense_account.reload.balance_minor
  end

  test "a balance sheet rule still merges an inbound transfer leg whose description matches an expense account" do
    sf_account, bank_account = create_linked_simplefin_account
    savings_sf_account, savings_account = create_linked_simplefin_account(remote_id: "acc_savings", name: "SF Test Savings")
    ImportRule.create!(user: @user, account: bank_account, match_pattern: "Internal Transfer", match_type: :exact)
    # Booked before the rule could pair it, so both legs share one expense account.
    placeholder = Account.create!(user: @user, currency: @currency, name: "Internal Transfer", kind: :expense)
    withdrawal = Transaction.create!(
      user: @user, currency: @currency, src_account: bank_account, dest_account: placeholder,
      amount_minor: 50000, description: "Internal Transfer", transacted_at: 1.day.ago
    )
    inbound = Simplefin::Transaction.create!(
      account: savings_sf_account, remote_id: "transfer_in", amount: "500.00", description: "Internal Transfer",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    assert_no_difference "Account.count" do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: savings_sf_account.id)
    end

    deposit = inbound.ledger_transactions.sole
    transfer = deposit.merged_into
    assert_not_nil transfer
    assert_equal transfer, withdrawal.reload.merged_into
    assert_equal bank_account, transfer.src_account
    assert_equal savings_account, transfer.dest_account
    assert_equal 0, placeholder.reload.balance_minor
    assert_equal(-50000, bank_account.reload.balance_minor)
    assert_equal 50000, savings_account.reload.balance_minor

    assert Transaction::Unmerge.new(transfer, user: @user).call
    assert_equal placeholder, deposit.reload.src_account
    assert_equal 50000, deposit.amount_minor
    assert_equal 0, placeholder.reload.balance_minor
    assert_equal 50000, savings_account.reload.balance_minor
  end

  test "a balance sheet rule with nothing to merge moves an inbound row off the matching expense account" do
    sf_account, bank_account = create_linked_simplefin_account
    credit_card = Account.create!(user: @user, currency: @currency, name: "Credit Card", kind: :liability)
    expense_account = Account.create!(user: @user, currency: @currency, name: "Card Payment", kind: :expense)
    ImportRule.create!(user: @user, account: credit_card, match_pattern: "Card Payment", match_type: :exact)
    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "transfer_unmatched", amount: "200.00", description: "Card Payment",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    assert_equal credit_card, sf_transaction.ledger_transactions.sole.src_account
    assert_equal 0, expense_account.reload.balance_minor
    assert_equal(-20000, credit_card.reload.balance_minor)
  end

  test "an inbound leg with no rule is still absorbed into the transfer that already covers it" do
    sf_account, bank_account = create_linked_simplefin_account
    savings_account = Account.create!(user: @user, currency: @currency, name: "Savings", kind: :asset)
    expense_account = Account.create!(user: @user, currency: @currency, name: "Internal Transfer", kind: :expense)
    Transaction.create!(
      user: @user, currency: @currency, src_account: savings_account, dest_account: bank_account,
      amount_minor: 30000, description: "Moved from savings", transacted_at: 1.day.ago
    )
    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "transfer_absorbed", amount: "300.00", description: "Internal Transfer",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)

    transfer = sf_transaction.ledger_transactions.sole.merged_into
    assert_equal savings_account, transfer.src_account
    assert_equal bank_account, transfer.dest_account
    assert_equal 0, expense_account.reload.balance_minor
    assert_equal 30000, bank_account.reload.balance_minor
  end

  test "a refund already imported from another feed is reconciled, not duplicated" do
    sf_account, bank_account = create_linked_simplefin_account
    expense_account = Account.create!(user: @user, currency: @currency, name: "Sample Store", kind: :expense)
    lf_account = Lunchflow::Account.create!(connection: lunchflow_connections(:one), remote_id: 951, name: "LF Test Checking", currency: "USD", balance: "0")
    AccountSource.create!(account: bank_account, sourceable: lf_account)
    lf_transaction = Lunchflow::Transaction.create!(
      account: lf_account, remote_id: "lf_refund", amount: "6.62", currency: "USD",
      description: "Sample Store", pending: false, date: 1.day.ago.to_date
    )
    Lunchflow::ImportTransactionsJob.perform_now(lunchflow_account_id: lf_account.id)
    sf_transaction = Simplefin::Transaction.create!(
      account: sf_account, remote_id: "sf_refund", amount: "6.62", description: "Sample Store",
      posted: 1.day.ago, transacted_at: 1.day.ago, pending: false
    )

    assert_no_difference "Transaction.count" do
      Simplefin::ImportTransactionsJob.perform_now(simplefin_account_id: sf_account.id)
    end

    assert_equal lf_transaction.ledger_transactions.sole, sf_transaction.ledger_transactions.sole
    assert_equal(-662, expense_account.reload.balance_minor)
  end

  private

    def create_linked_simplefin_account(remote_id: "acc_test", name: "SF Test Checking")
      sf_account = Simplefin::Account.create!(
        connection: simplefin_connections(:one),
        remote_id: remote_id,
        name: name,
        currency: "USD",
        balance: "1000.00"
      )

      bank_account = Account.create!(
        user: @user,
        currency: @currency,
        name: "Linked #{name}",
        kind: :asset
      )
      AccountSource.create!(account: bank_account, sourceable: sf_account)

      [ sf_account, bank_account ]
    end
end
