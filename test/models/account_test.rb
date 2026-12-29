require "test_helper"

class AccountTest < ActiveSupport::TestCase
  setup do
    @account = accounts(:one)
  end

  test "initializes balance_minor to 0 for new real accounts" do
    account = Account.new(user: users(:one), currency: currencies(:usd), kind: :asset, name: "Test")

    account.save!

    assert_equal 0, account.balance_minor
  end

  test "doesn't initialize balance_minor to 0 for new virtual accounts" do
    account = Account.new(user: users(:one), kind: :revenue, name: "Virtual", virtual: true)

    account.save!

    assert_nil account.balance_minor
  end

  test "opening_balance_for finds existing opening balance account" do
    account = accounts(:opening_balance_expense)

    assert_no_difference("Account.count") do
      assert_equal account, Account.opening_balance_for(user: account.user, kind: account.kind)
    end
  end

  test "opening_balance_for creates new opening balance account it doesn't exist" do
    assert_difference("Account.count") do
      Account.opening_balance_for(user: users(:one), kind: :expense)
    end
  end

  test "opening_balance_for raises RecordInvalid when invalid" do
    assert_raises(ActiveRecord::RecordInvalid) do
      Account.opening_balance_for(user: nil, kind: :expense)
    end
  end

  test "opening_balance_for returns existing account when stored name differs in case" do
    user = users(:one)
    existing = Account.create!(user: user, kind: :revenue, name: "opening balance", virtual: true)

    assert_no_difference("Account.count") do
      assert_equal existing, Account.opening_balance_for(user: user, kind: :revenue)
    end
  end

  test "opening_balance_for handles RecordNotUnique race" do
    user = users(:one)
    Account.stub :create!, ->(*, **) {
      Account.insert!({ user_id: user.id, kind: Account.kinds[:revenue], name: "Opening Balance", virtual: true, created_at: Time.current, updated_at: Time.current })
      raise ActiveRecord::RecordNotUnique
    } do
      result = Account.opening_balance_for(user: user, kind: :revenue)
      assert_equal "Opening Balance", result.name
      assert result.virtual
      assert_equal "revenue", result.kind
    end
  end

  test "opening_balance_for raises RecordNotUnique when no record can be re-found" do
    Account.stub :create!, ->(*, **) { raise ActiveRecord::RecordNotUnique } do
      assert_raises(ActiveRecord::RecordNotUnique) do
        Account.opening_balance_for(user: users(:one), kind: :revenue)
      end
    end
  end

  test "opening_balance_for handles RecordInvalid race when name has already been taken" do
    user = users(:one)
    Account.stub :create!, ->(*, **) {
      Account.insert!({ user_id: user.id, kind: Account.kinds[:revenue], name: "Opening Balance", virtual: true, created_at: Time.current, updated_at: Time.current })
      record = Account.new(user: user, kind: :revenue, name: "Opening Balance", virtual: true)
      record.errors.add(:name, :taken)
      raise ActiveRecord::RecordInvalid, record
    } do
      result = Account.opening_balance_for(user: user, kind: :revenue)
      assert_equal "Opening Balance", result.name
      assert result.virtual
      assert_equal "revenue", result.kind
    end
  end

  test "opening_balance_for re-raises RecordInvalid for non-uniqueness validation failures" do
    user = users(:one)
    Account.stub :create!, ->(*, **) {
      record = Account.new(user: user, kind: :revenue, name: "Opening Balance", virtual: true)
      record.errors.add(:kind, :blank)
      raise ActiveRecord::RecordInvalid, record
    } do
      error = assert_raises(ActiveRecord::RecordInvalid) do
        Account.opening_balance_for(user: user, kind: :revenue)
      end
      assert error.record.errors.of_kind?(:kind, :blank)
    end
  end

  test "find_or_create_for_import returns existing account when description case differs from stored name" do
    user = users(:one)
    currency = currencies(:usd)
    existing = user.accounts.create!(name: "Coffee Shop", kind: :expense, currency: currency)

    assert_no_difference("Account.count") do
      assert_equal existing, Account.find_or_create_for_import(user: user, description: "COFFEE SHOP", kind: :expense, currency: currency)
    end
  end

  test "find_or_create_for_import handles RecordNotUnique race" do
    user = users(:one)
    currency = currencies(:usd)
    description = "RaceConditionMerchant"

    accounts_proxy = user.accounts
    accounts_proxy.stub :create!, ->(*, **) {
      Account.insert!({ user_id: user.id, kind: Account.kinds[:expense], name: description, currency_id: currency.id, balance_minor: 0, virtual: false, created_at: Time.current, updated_at: Time.current })
      raise ActiveRecord::RecordNotUnique
    } do
      user.stub :accounts, accounts_proxy do
        result = Account.find_or_create_for_import(user: user, description: description, kind: :expense, currency: currency)
        assert_equal description, result.name
        assert_equal "expense", result.kind
      end
    end
  end

  test "find_or_create_for_import raises RecordNotUnique when no record can be re-found" do
    user = users(:one)
    currency = currencies(:usd)

    accounts_proxy = user.accounts
    accounts_proxy.stub :create!, ->(*, **) { raise ActiveRecord::RecordNotUnique } do
      user.stub :accounts, accounts_proxy do
        assert_raises(ActiveRecord::RecordNotUnique) do
          Account.find_or_create_for_import(user: user, description: "NeverExistedAccount", kind: :expense, currency: currency)
        end
      end
    end
  end

  test "find_or_create_for_import handles RecordInvalid race when name has already been taken" do
    user = users(:one)
    currency = currencies(:usd)
    description = "RaceConditionMerchantInvalid"

    accounts_proxy = user.accounts
    accounts_proxy.stub :create!, ->(*, **) {
      Account.insert!({ user_id: user.id, kind: Account.kinds[:expense], name: description, currency_id: currency.id, balance_minor: 0, virtual: false, created_at: Time.current, updated_at: Time.current })
      record = Account.new(user: user, kind: :expense, name: description, currency: currency)
      record.errors.add(:name, :taken)
      raise ActiveRecord::RecordInvalid, record
    } do
      user.stub :accounts, accounts_proxy do
        result = Account.find_or_create_for_import(user: user, description: description, kind: :expense, currency: currency)
        assert_equal description, result.name
        assert_equal "expense", result.kind
      end
    end
  end

  test "find_or_create_for_import re-raises RecordInvalid for non-uniqueness validation failures" do
    user = users(:one)
    currency = currencies(:usd)

    accounts_proxy = user.accounts
    accounts_proxy.stub :create!, ->(*, **) {
      record = Account.new(user: user, kind: :expense, name: "Whatever", currency: currency)
      record.errors.add(:currency, :blank)
      raise ActiveRecord::RecordInvalid, record
    } do
      user.stub :accounts, accounts_proxy do
        error = assert_raises(ActiveRecord::RecordInvalid) do
          Account.find_or_create_for_import(user: user, description: "Whatever", kind: :expense, currency: currency)
        end
        assert error.record.errors.of_kind?(:currency, :blank)
      end
    end
  end

  test "find_or_create_for_import preserves long descriptions" do
    user = users(:one)
    currency = currencies(:usd)
    long_description = "A" * 100

    account = Account.find_or_create_for_import(user: user, description: long_description, kind: :expense, currency: currency)

    assert_equal long_description, account.name
  end

  test "find_or_create_for_import passes description as-is" do
    user = users(:one)
    currency = currencies(:usd)

    account = Account.find_or_create_for_import(user: user, description: "  Multiple   Spaces   Store  ", kind: :expense, currency: currency)

    assert_equal "  Multiple   Spaces   Store  ", account.name
  end

  test "counterpart_for_import returns the same-named expense account for money coming in, whatever the case" do
    user = users(:one)
    expense = user.accounts.create!(name: "Sample Store", kind: :expense, currency: currencies(:usd))

    assert_no_difference "Account.count" do
      assert_equal expense, Account.counterpart_for_import(user: user, description: "SAMPLE STORE", ledger_side: :dest, currency: currencies(:usd))
    end
  end

  test "counterpart_for_import prefers the expense account when a revenue account has the same name" do
    user = users(:one)
    user.accounts.create!(name: "Sample Store", kind: :revenue, currency: currencies(:usd))
    expense = user.accounts.create!(name: "Sample Store", kind: :expense, currency: currencies(:usd))

    assert_equal expense, Account.counterpart_for_import(user: user, description: "Sample Store", ledger_side: :dest, currency: currencies(:usd))
  end

  test "counterpart_for_import uses, then creates, a revenue account when no expense account matches" do
    user = users(:one)
    users(:two).accounts.create!(name: "Sample Employer", kind: :expense, currency: currencies(:usd))

    created = nil
    assert_difference "Account.count", 1 do
      created = Account.counterpart_for_import(user: user, description: "Sample Employer", ledger_side: :dest, currency: currencies(:usd))
    end
    assert created.revenue?
    assert_equal user, created.user
    assert_no_difference "Account.count" do
      assert_equal created, Account.counterpart_for_import(user: user, description: "Sample Employer", ledger_side: :dest, currency: currencies(:usd))
    end
  end

  test "counterpart_for_import passes over an expense account in another currency" do
    user = users(:one)
    user.accounts.create!(name: "Sample Store", kind: :expense, currency: currencies(:eur))

    counterpart = Account.counterpart_for_import(user: user, description: "Sample Store", ledger_side: :dest, currency: currencies(:usd))
    assert counterpart.revenue?
    assert_equal currencies(:usd), counterpart.currency
  end

  test "counterpart_for_import passes over the virtual opening balance account" do
    user = users(:one)
    virtual = Account.opening_balance_for(user: user, kind: :expense)
    virtual.update_columns(currency_id: currencies(:usd).id)
    revenue = Account.opening_balance_for(user: user, kind: :revenue)

    assert_equal revenue, Account.counterpart_for_import(user: user, description: "Opening Balance", ledger_side: :dest, currency: currencies(:usd))
  end

  test "counterpart_for_import never sends money going out to a revenue account" do
    user = users(:one)
    user.accounts.create!(name: "Sample Employer", kind: :revenue, currency: currencies(:usd))

    assert Account.counterpart_for_import(user: user, description: "Sample Employer", ledger_side: :src, currency: currencies(:usd)).expense?
  end

  test "reset_balance recalculates balance from sum of transactions" do
    account = accounts(:asset_account)
    deposits = Transaction.where(dest_account: account).sum(:amount_minor)
    withdrawals = Transaction.where(src_account: account).sum(:amount_minor)
    expected = deposits - withdrawals

    account.update!(balance_minor: 0)
    account.reset_balance

    assert_equal expected, account.balance_minor
  end

  test "reset_balance stays exact for 18-decimal amounts" do
    eth = currencies(:eth)
    wallet = Account.create!(user: users(:one), currency: eth, name: "ETH Wallet", kind: :asset)
    Transaction.create!(
      user: users(:one), src_account: accounts(:revenue_account), dest_account: wallet,
      amount_minor: 10**21 + 1, currency: eth, transacted_at: Time.current
    )
    Transaction.create!(
      user: users(:one), src_account: wallet, dest_account: accounts(:expense_account),
      amount_minor: 5000, currency: currencies(:usd),
      fx_amount_minor: 10**18, fx_currency: eth, transacted_at: Time.current
    )

    wallet.update_column(:balance_minor, 0)
    wallet.reset_balance

    assert_equal 10**21 + 1 - 10**18, wallet.reload.balance_minor
    assert_kind_of Integer, wallet.balance_minor
  end

  test "reset_balance does not recalculate balances for virtual accounts" do
    account = accounts(:opening_balance_expense)

    assert_not account.reset_balance
  end

  test "reset_balance uses fx_amount_minor for withdrawals from src account" do
    account = accounts(:eur_asset_account)
    dest = accounts(:expense_account)

    Transaction.create!(
      user: users(:one),
      category: categories(:one),
      src_account: account,
      dest_account: dest,
      amount_minor: 5000,
      fx_amount_minor: 4600,
      fx_currency: currencies(:eur),
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    account.update_column(:balance_minor, 0)
    account.reset_balance

    assert_equal(-4600, account.balance_minor)
  end

  test "linkable scope returns only asset and liability accounts" do
    linkable = Account.linkable

    assert_includes linkable, accounts(:asset_account)
    assert_includes linkable, accounts(:liability_account)
    assert_includes linkable, accounts(:linked_asset)
    assert_includes linkable, accounts(:unlinked_liability)

    assert_not_includes linkable, accounts(:expense_account)
    assert_not_includes linkable, accounts(:revenue_account)
  end

  test "unlinked scope returns accounts without sourceable association" do
    unlinked = Account.unlinked

    assert_includes unlinked, accounts(:asset_account)
    assert_includes unlinked, accounts(:liability_account)
    assert_includes unlinked, accounts(:expense_account)
    assert_includes unlinked, accounts(:revenue_account)
    assert_includes unlinked, accounts(:unlinked_liability)

    assert_not_includes unlinked, accounts(:linked_asset)
    assert_not_includes unlinked, accounts(:lunchflow_linked_asset)
  end

  test "linkable.unlinked chains scopes correctly" do
    linkable_unlinked = Account.linkable.unlinked

    assert_includes linkable_unlinked, accounts(:asset_account)
    assert_includes linkable_unlinked, accounts(:liability_account)
    assert_includes linkable_unlinked, accounts(:unlinked_liability)

    # Linked account should be excluded
    assert_not_includes linkable_unlinked, accounts(:linked_asset)

    # Non-linkable accounts should be excluded
    assert_not_includes linkable_unlinked, accounts(:expense_account)
    assert_not_includes linkable_unlinked, accounts(:revenue_account)
  end

  test "balance_sheet? is true for asset accounts" do
    assert accounts(:asset_account).balance_sheet?
  end

  test "balance_sheet? is true for liability accounts" do
    assert accounts(:liability_account).balance_sheet?
  end

  test "balance_sheet? is true for equity accounts" do
    account = Account.new(kind: :equity)
    assert account.balance_sheet?
  end

  test "balance_sheet? is false for expense accounts" do
    assert_not accounts(:expense_account).balance_sheet?
  end

  test "balance_sheet? is false for revenue accounts" do
    assert_not accounts(:revenue_account).balance_sheet?
  end

  test "linkable? is true for asset and liability accounts" do
    assert accounts(:asset_account).linkable?
    assert accounts(:liability_account).linkable?
  end

  test "linkable? is false for equity, expense, and revenue accounts" do
    equity = Account.create!(user: users(:one), currency: currencies(:usd), name: "Equity", kind: :equity)

    assert_not equity.linkable?
    assert_not accounts(:expense_account).linkable?
    assert_not accounts(:revenue_account).linkable?
  end

  test "empty? is false if account contains transactions" do
    @account.dest_transactions << transactions(:one)

    assert_not @account.empty?
  end

  test "empty? is true if account has no transactions" do
    @account.src_transactions.destroy_all
    @account.dest_transactions.destroy_all

    assert @account.empty?
  end

  test "empty? counts merged-away transactions so a merge reference is not empty" do
    # A merged transaction keeps its original src/dest accounts (zeroed, merged_into set), and
    # unmerge restores them in place — so the account must stay non-empty even though the
    # transaction is hidden from the unmerged scope. Bulk cleanup depends on this invariant.
    expense = Account.create!(user: users(:one), name: "Merge Reference Expense", kind: :expense, currency: currencies(:usd))
    revenue = Account.create!(user: users(:one), name: "Merge Reference Revenue", kind: :revenue, currency: currencies(:usd))
    withdrawal = Transaction.create!(
      user: users(:one), src_account: accounts(:asset_account), dest_account: expense,
      amount_minor: 750, currency: currencies(:usd), transacted_at: 1.day.ago
    )
    deposit = Transaction.create!(
      user: users(:one), src_account: revenue, dest_account: accounts(:linked_asset),
      amount_minor: 750, currency: currencies(:usd), transacted_at: 1.day.ago
    )
    assert Transaction::Merge.new(withdrawal, deposit, user: users(:one)).call

    assert_equal 0, Transaction.unmerged.where(dest_account: expense).count, "the merged-away transaction is hidden from the unmerged scope"
    assert_not expense.empty?, "a merge reference still references its zeroed transaction, so it is not empty"
  end

  test "empty? is true if account only has an opening balance transaction" do
    @account.src_transactions.destroy_all
    @account.dest_transactions.destroy_all
    @account.opening_balance_amount = "10.00"
    @account.opening_balance_transacted_at = 1.month.ago

    @account.save!

    assert_not_nil @account.opening_balance_transaction
    assert_equal 1, @account.dest_transactions.count
    assert @account.empty?
  end

  test "real? is true if account is not virtual" do
    assert @account.real?
  end

  test "updates associated accounts on positive opening balance" do
    account = accounts(:liability_account_with_opening_balance)
    account.opening_balance_amount = "10.00"
    account.opening_balance_transacted_at = 1.month.ago

    account.save!
    t = account.opening_balance_transaction

    assert_equal Account.opening_balance_for(user: account.user, kind: :revenue), t.src_account
    assert_equal account, t.dest_account
  end

  test "updates associated accounts on negative opening balance" do
    account = accounts(:asset_account_with_opening_balance)
    account.opening_balance_amount = "-10.00"
    account.opening_balance_transacted_at = 1.month.ago

    account.save!
    t = account.opening_balance_transaction

    assert_equal account, t.src_account
    assert_equal Account.opening_balance_for(user: account.user, kind: :expense), t.dest_account
    assert_equal 1000, t.amount_minor, "negative opening balance amount_minor should be persisted as its absolute value"
  end

  test "opening balance matches account's currency after save" do
    account = accounts(:asset_account_with_opening_balance)
    account.opening_balance_amount = "5.00"
    account.opening_balance_transacted_at = 1.month.ago

    account.save!

    assert_equal account.currency, account.opening_balance_transaction.currency
  end

  test "cleared_at matches transacted_at for opening balance" do
    account = accounts(:asset_account_with_opening_balance)
    date = 6.months.ago
    account.opening_balance_amount = "5.00"
    account.opening_balance_transacted_at = date

    account.save!
    t = account.opening_balance_transaction

    assert_equal t.transacted_at, t.cleared_at
  end

  test "opening_balance_amount_minor returns positive for asset account with positive opening balance" do
    account = accounts(:asset_account_with_opening_balance)

    assert_equal 1000, account.opening_balance_amount_minor
  end

  test "opening_balance_amount_minor returns negative for liability account with negative opening balance" do
    account = accounts(:liability_account_with_opening_balance)

    assert_equal(-1000, account.opening_balance_amount_minor)
  end

  test "opening_balance_amount_minor returns nil when no opening balance transaction" do
    assert_nil @account.opening_balance_amount_minor
  end

  test "opening_balance_amount reads positive amount from persisted transaction" do
    # src_account is the virtual opening balance revenue account (real? = false)
    # so the ternary takes the false branch and returns t.amount directly (positive)
    account = accounts(:asset_account_with_opening_balance)
    assert account.opening_balance_amount > 0
  end

  test "opening_balance_amount reads negative amount from persisted transaction" do
    # src_account is the account itself (real? = true)
    # so the ternary takes the true branch and returns -t.amount (negative)
    account = accounts(:liability_account_with_opening_balance)
    assert account.opening_balance_amount < 0
  end

  test "real? is false if account is virtual" do
    @account.update!(virtual: true)

    assert_not @account.real?
  end

  test "real scope excludes virtual accounts" do
    assert_not Account.real.include?(accounts(:opening_balance_revenue))
    assert_not Account.real.include?(accounts(:opening_balance_expense))
  end

  test "account is valid if opening_balance_amount is blank" do
    @account.opening_balance_amount = ""
    @account.opening_balance_transacted_at = 1.month.ago

    assert @account.valid?
  end

  test "account is valid when both opening balance fields submitted blank (e.g. from form)" do
    # Regression: assigning blank values for both fields should not trigger
    # opening balance callbacks, so a nil transacted_at must not cause a
    # validation error when no opening balance is being set.
    @account.opening_balance_amount = ""
    @account.opening_balance_transacted_at = nil

    assert @account.valid?
  end

  test "account is valid if opening_balance_amount is zero" do
    @account.opening_balance_amount = 0
    @account.opening_balance_transacted_at = 1.month.ago

    assert @account.valid?
  end

  test "account is invalid if opening_balance_amount is not a number" do
    @account.opening_balance_amount = "invalid"
    @account.opening_balance_transacted_at = 1.month.ago

    assert @account.invalid?
    assert_includes @account.errors["opening_balance_amount"], "is not a number"
  end

  test "account is invalid if opening_balance_amount is set on an expense account" do
    account = accounts(:expense_account)
    account.opening_balance_amount = "10.00"
    account.opening_balance_transacted_at = 1.month.ago

    assert account.invalid?
    assert_includes account.errors[:opening_balance_amount], "is not allowed for expense accounts"
  end

  test "account is invalid if opening_balance_transacted_at is blank" do
    @account.opening_balance_amount = 1
    @account.opening_balance_transacted_at = nil

    assert @account.invalid?
    assert_includes @account.errors["opening_balance_transacted_at"], "can't be blank"
  end

  test "opening balance transaction errors on unknown attributes propagate with generic attribute name" do
    # Trigger an error the opening balance transaction for an attribute that is not
    # :amount, :amount_minor, or :transacted_at so the else branch in the case stmt is exercised.
    # A nil currency causes a :currency error on the transaction.
    account = Account.new(name: "Test", kind: :asset, user: users(:one), virtual: false)
    account.opening_balance_amount = "10.00"
    account.opening_balance_transacted_at = 1.month.ago

    account.valid?

    assert account.errors[:"opening_balance_transaction.currency"].present?
  end

  test "opening balance transaction is saved on account save" do
    @account.opening_balance_amount = "1"
    @account.opening_balance_transacted_at = 1.month.ago
    assert @account.opening_balance_transaction.nil?

    @account.save!

    assert @account.opening_balance_transaction.persisted?
  end

  test "updating only opening_balance_transacted_at re-saves existing opening balance transaction" do
    # Exercises the else branch in assign_opening_balance_transaction_attributes and the
    # amount_minor.to_i.zero? path in save_or_destroy, reached when @opening_balance_amount
    # is not set but an opening balance transaction already exists.
    account = accounts(:asset_account_with_opening_balance)
    new_date = 2.months.ago
    account.opening_balance_transacted_at = new_date

    account.save!

    assert_in_delta new_date, account.opening_balance_transaction.transacted_at, 1.second
  end

  test "updating only opening_balance_transacted_at preserves direction of a negative opening balance" do
    # Regression: direction must be derived from src/dest account roles, not from
    # the sign of amount_minor (which is now always stored positive).
    account = accounts(:liability_account_with_opening_balance)
    original_src = account.opening_balance_transaction.src_account
    new_date = 3.months.ago
    account.opening_balance_transacted_at = new_date

    account.save!

    assert_equal original_src, account.opening_balance_transaction.src_account
    assert_in_delta new_date, account.opening_balance_transaction.transacted_at, 1.second
  end

  test "opening balance transaction is destroyed if amount is blank" do
    @account.opening_balance_amount = "1"
    @account.opening_balance_transacted_at = 1.month.ago

    @account.save!

    @account.opening_balance_amount = ""

    assert_difference("Transaction.count", -1) do
      @account.save!
    end

    assert_nil @account.opening_balance_transaction, "memoized opening_balance_transaction should be cleared after destroy"
  end

  test "opening balance transaction is destroyed if amount is zero" do
    @account.opening_balance_amount = "1"
    @account.opening_balance_transacted_at = 1.month.ago

    @account.save!

    @account.opening_balance_amount = 0

    assert_difference("Transaction.count", -1) do
      @account.save!
    end
  end

  test "destroys account with only a revenue opening balance transaction" do
    @account.opening_balance_amount = "10.00"
    @account.opening_balance_transacted_at = Time.current
    @account.save!
    transaction = @account.opening_balance_transaction

    assert_difference("Account.count", -1) do
      @account.destroy
    end

    assert_raises(ActiveRecord::RecordNotFound) { transaction.reload }
  end

  test "destroys account with only a expense opening balance transaction" do
    @account.opening_balance_amount = "-10.00"
    @account.opening_balance_transacted_at = Time.current
    @account.save!
    transaction = @account.opening_balance_transaction

    assert_difference("Account.count", -1) do
      @account.destroy
    end

    assert_raises(ActiveRecord::RecordNotFound) { transaction.reload }
  end

  test "does not destroy account with one non-opening src transaction" do
    @account.src_transactions.create!(
      user: @account.user,
      dest_account: accounts(:expense_account),
      amount_minor: -1000,
      transacted_at: Time.current,
    )

    assert_no_difference("Account.count") do
      @account.destroy
    end
  end

  test "does not destroy account with one non-opening dest transaction" do
    @account.dest_transactions.create!(
      user: @account.user,
      src_account: accounts(:revenue_account),
      amount_minor: 1000,
      transacted_at: Time.current,
    )
    @account.reload

    assert_no_difference("Account.count") do
      @account.destroy
    end
  end

  test "does not destroy account with many transactions" do
    assert_no_difference("Account.count") do
      accounts(:asset_account).destroy
    end
  end

  test "rejects duplicate account name within same user and kind" do
    existing = accounts(:expense_account)
    duplicate = Account.new(user: existing.user, currency: currencies(:usd), name: existing.name, kind: existing.kind)
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:name], "has already been taken"
  end

  test "allows same account name with different kind" do
    existing = accounts(:expense_account)
    different_kind = Account.new(user: existing.user, currency: currencies(:usd), name: existing.name, kind: :revenue)
    assert different_kind.valid?
  end

  test "rejects reserved name for real accounts" do
    account = Account.new(user: users(:one), currency: currencies(:usd), name: "Opening Balance", kind: :asset)
    assert_not account.valid?
    assert_includes account.errors[:name], "is reserved"
  end

  test "allows reserved name for virtual accounts" do
    account = Account.new(user: users(:one), name: "Opening Balance", kind: :expense, virtual: true)
    assert account.valid?
  end

  test "rejects duplicate account name with different casing" do
    existing = accounts(:expense_account)
    duplicate = Account.new(user: existing.user, currency: currencies(:usd), name: existing.name.upcase, kind: existing.kind)
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:name], "has already been taken"
  end

  test "reported_balances lists each linked source's balance with no difference when it matches the ledger" do
    account = accounts(:linked_asset)
    account.update_column(:balance_minor, 100_000)

    reported = account.reported_balances

    assert_equal 1, reported.size
    assert_equal simplefin_accounts(:linked_one), reported.first.sourceable
    assert_equal 100_000, reported.first.balance_minor
    assert_equal 0, reported.first.difference_minor
    assert_equal simplefin_accounts(:linked_one).balance_date, reported.first.as_of
  end

  test "reported_balances gives the ledger minus the reported balance when they differ" do
    account = accounts(:lunchflow_linked_asset)
    account.update_column(:balance_minor, 240_000)

    reported = account.reported_balances.sole

    assert_equal 250_000, reported.balance_minor
    assert_equal(-10_000, reported.difference_minor)
    assert reported.comparable?
  end

  test "reported_balances dates a Lunch Flow balance by when it last changed, not the connection's refresh" do
    account = accounts(:lunchflow_linked_asset)
    changed_at = Time.zone.parse("2026-04-20 09:30:00")
    lunchflow_accounts(:linked_one).update_column(:balance_changed_at, changed_at)
    lunchflow_connections(:one).update_column(:refreshed_at, Time.zone.parse("2026-05-01 00:00:00"))

    assert_equal changed_at, account.reported_balances.sole.as_of
  end

  test "reported_balances does not compare a source that reports in another currency" do
    account = accounts(:linked_asset)
    account.update_column(:balance_minor, 100_000)
    simplefin_accounts(:linked_one).update_column(:currency, "EUR")

    reported = account.reported_balances.sole

    assert_not reported.comparable?
    assert_nil reported.balance_minor
    assert_nil reported.difference_minor
  end

  test "reported_balances compares an owed liability balance without flipping its sign" do
    account = accounts(:unlinked_liability)
    account.update_column(:balance_minor, -45_067)
    simplefin_account = simplefin_accounts(:unlinked_one)
    simplefin_account.update!(balance: "-450.67")
    AccountSource.create!(account: account, sourceable: simplefin_account)

    reported = account.reported_balances.sole

    assert_equal(-45_067, reported.balance_minor)
    assert_equal 0, reported.difference_minor
  end

  test "reported_balances skips a source that reports no balance" do
    account = accounts(:linked_asset)
    simplefin_accounts(:linked_one).update_column(:balance, nil)

    assert_empty account.reported_balances
  end

  test "reported_balances is empty for an account with no sources" do
    assert_empty accounts(:asset_account).reported_balances
  end

  test "sources_with_positions lists only the linked sources that have holdings" do
    assert_equal [ simplefin_accounts(:linked_one) ], accounts(:linked_asset).sources_with_positions
    assert_empty accounts(:lunchflow_linked_asset).sources_with_positions
    assert_empty Account.new(virtual: true).sources_with_positions
  end


  test "broadcast_summary_update replaces the account's summary header on its own stream" do
    account = accounts(:linked_asset)

    streams = capture_turbo_stream_broadcasts([ account, :summary ]) do
      account.broadcast_summary_update
    end

    stream = streams.sole
    assert_equal "replace", stream["action"]
    assert_equal ActionView::RecordIdentifier.dom_id(account, :summary), stream["target"]
    template = stream.at("template").inner_html
    assert_includes template, account.name
    assert_includes template, "account-summary__balance"
  end

  test "broadcast_summary_update does nothing for a virtual account" do
    account = Account.opening_balance_for(user: users(:one), kind: :revenue)

    assert_no_turbo_stream_broadcasts([ account, :summary ]) do
      account.broadcast_summary_update
    end
  end

  test "renaming an account broadcasts its summary header" do
    account = accounts(:expense_account)

    assert_turbo_stream_broadcasts([ account, :summary ], count: 1) do
      account.update!(name: "Renamed Expense")
    end
  end

  test "changing an account's currency broadcasts its summary header" do
    account = accounts(:asset_account)

    assert_turbo_stream_broadcasts([ account, :summary ], count: 1) do
      account.update!(currency: currencies(:eur))
    end
  end

  test "a change other than name, kind, or currency does not broadcast the summary header" do
    account = accounts(:asset_account)

    assert_no_turbo_stream_broadcasts([ account, :summary ]) do
      account.update!(balance_minor: 500)
    end
  end

  test "broadcast_sidebar_update emits an update turbo stream targeting the account's sidebar link" do
    account = accounts(:asset_account)

    streams = capture_turbo_stream_broadcasts([ account.user, :sidebar ]) do
      account.broadcast_sidebar_update
    end

    assert_equal 1, streams.size
    stream = streams.first
    assert_equal "update", stream["action"]
    assert_equal ActionView::RecordIdentifier.dom_id(account, :sidebar_link), stream["target"]
    template = stream.at("template").inner_html
    assert_includes template, "account__name"
    assert_includes template, "account__balance"
    assert_includes template, account.name
  end

  test "setting an opening balance broadcasts only the real account's sidebar" do
    account = Account.create!(user: users(:one), currency: currencies(:usd), name: "Brokerage", kind: :asset)
    Account.opening_balance_for(user: account.user, kind: :revenue) # ensure virtual counterpart exists

    streams = capture_turbo_stream_broadcasts([ account.user, :sidebar ]) do
      account.update!(opening_balance_amount: "100", opening_balance_transacted_at: 1.month.ago)
    end

    assert_equal 1, streams.size
    assert_equal ActionView::RecordIdentifier.dom_id(account, :sidebar_link), streams.first["target"]
  end

  test "changing an opening balance broadcasts the real account's sidebar" do
    account = accounts(:asset_account_with_opening_balance)

    streams = capture_turbo_stream_broadcasts([ account.user, :sidebar ]) do
      account.update!(opening_balance_amount: "999", opening_balance_transacted_at: 1.month.ago)
    end

    assert_equal 1, streams.size
    assert_equal ActionView::RecordIdentifier.dom_id(account, :sidebar_link), streams.first["target"]
  end

  test "clearing an opening balance broadcasts the real account's sidebar" do
    account = accounts(:asset_account_with_opening_balance)

    streams = capture_turbo_stream_broadcasts([ account.user, :sidebar ]) do
      account.update!(opening_balance_amount: "0", opening_balance_transacted_at: 1.month.ago)
    end

    assert_equal 1, streams.size
    assert_equal ActionView::RecordIdentifier.dom_id(account, :sidebar_link), streams.first["target"]
  end

  test "renaming a real account emits a single update turbo stream with the new name" do
    account = accounts(:asset_account)

    streams = capture_turbo_stream_broadcasts([ account.user, :sidebar ]) do
      account.update!(name: "Renamed Asset")
    end

    assert_equal 1, streams.size
    stream = streams.first
    assert_equal "update", stream["action"]
    assert_equal ActionView::RecordIdentifier.dom_id(account, :sidebar_link), stream["target"]
    assert_includes stream.at("template").inner_html, "Renamed Asset"
  end

  test "touching an unrelated attribute on a real account does not broadcast a sidebar update" do
    account = accounts(:asset_account)

    streams = capture_turbo_stream_broadcasts([ account.user, :sidebar ]) do
      account.touch
    end

    assert_empty streams
  end

  test "creating a real account emits an append turbo stream to the kind's ul" do
    user = users(:one)

    streams = capture_turbo_stream_broadcasts([ user, :sidebar ]) do
      @new_account = Account.create!(user: user, currency: currencies(:usd), name: "Brand New", kind: :asset)
    end

    append = streams.find { |s| s["action"] == "append" }
    assert append, "expected an append stream for the new account"
    assert_equal Account.sidebar_kind_target_id("asset"), append["target"]
    template = append.at("template").inner_html
    assert_includes template, ActionView::RecordIdentifier.dom_id(@new_account, :sidebar_item)
    assert_includes template, "Brand New"
  end

  test "creating a virtual account does not broadcast a sidebar append" do
    user = users(:one)

    streams = capture_turbo_stream_broadcasts([ user, :sidebar ]) do
      Account.opening_balance_for(user: user, kind: :asset)
    end

    assert_empty streams.select { |s| s["action"] == "append" }
  end

  test "destroying a real account emits a remove turbo stream for the sidebar item" do
    account = Account.create!(user: users(:one), currency: currencies(:usd), name: "Throwaway", kind: :asset)

    streams = capture_turbo_stream_broadcasts([ account.user, :sidebar ]) do
      account.destroy!
    end

    remove = streams.find { |s| s["action"] == "remove" }
    assert remove, "expected a remove stream"
    assert_equal ActionView::RecordIdentifier.dom_id(account, :sidebar_item), remove["target"]
  end

  test "changing an account's kind emits remove + append to the new kind's ul" do
    account = Account.create!(user: users(:one), currency: currencies(:usd), name: "Shiftable", kind: :asset)

    streams = capture_turbo_stream_broadcasts([ account.user, :sidebar ]) do
      account.update!(kind: :liability)
    end

    removes = streams.select { |s| s["action"] == "remove" && s["target"] == ActionView::RecordIdentifier.dom_id(account, :sidebar_item) }
    appends = streams.select { |s| s["action"] == "append" && s["target"] == Account.sidebar_kind_target_id("liability") }
    updates = streams.select { |s| s["action"] == "update" }
    assert_equal 1, removes.size
    assert_equal 1, appends.size
    assert_empty updates, "rename broadcast should not fire when kind changes"
  end

  test "simultaneous name and kind change emits only the move broadcasts" do
    account = Account.create!(user: users(:one), currency: currencies(:usd), name: "Original", kind: :asset)

    streams = capture_turbo_stream_broadcasts([ account.user, :sidebar ]) do
      account.update!(name: "Moved", kind: :liability)
    end

    removes = streams.select { |s| s["action"] == "remove" }
    appends = streams.select { |s| s["action"] == "append" }
    updates = streams.select { |s| s["action"] == "update" }
    assert_equal 1, removes.size
    assert_equal 1, appends.size
    assert_empty updates, "rename broadcast should not fire alongside a move"
    assert_includes appends.first.at("template").inner_html, "Moved"
  end

  test "broadcast_sidebar_insert renders without raising when no request is in scope" do
    account = accounts(:asset_account)

    assert_nothing_raised do
      account.broadcast_sidebar_insert
    end
  end

  test "in_sidebar scope keeps real asset, liability, and equity accounts only" do
    Account.create!(user: users(:one), currency: currencies(:usd), name: "Retained Earnings", kind: :equity)
    Account.opening_balance_for(user: users(:one), kind: :asset)

    kinds = users(:one).accounts.in_sidebar.distinct.pluck(:kind)
    assert_equal %w[ asset equity liability ], kinds.sort
    assert users(:one).accounts.in_sidebar.none?(&:virtual?)
  end

  test "in_sidebar? is false for expense, revenue, and virtual accounts" do
    assert accounts(:asset_account).in_sidebar?
    assert accounts(:liability_account).in_sidebar?
    assert_not accounts(:expense_account).in_sidebar?
    assert_not accounts(:revenue_account).in_sidebar?
    assert_not Account.opening_balance_for(user: users(:one), kind: :asset).in_sidebar?
  end

  test "creating an expense or revenue account does not broadcast to the sidebar" do
    user = users(:one)

    streams = capture_turbo_stream_broadcasts([ user, :sidebar ]) do
      Account.create!(user: user, currency: currencies(:usd), name: "New Vendor", kind: :expense)
      Account.create!(user: user, currency: currencies(:usd), name: "New Payer", kind: :revenue)
    end

    assert_empty streams
  end

  test "renaming, updating, or destroying an expense account does not broadcast to the sidebar" do
    account = Account.create!(user: users(:one), currency: currencies(:usd), name: "Hidden Vendor", kind: :expense)

    streams = capture_turbo_stream_broadcasts([ account.user, :sidebar ]) do
      account.update!(name: "Renamed Vendor")
      account.broadcast_sidebar_update
      account.destroy!
    end

    assert_empty streams
  end

  test "changing an expense account into an asset appends it without a remove" do
    account = Account.create!(user: users(:one), currency: currencies(:usd), name: "Promoted", kind: :expense)

    streams = capture_turbo_stream_broadcasts([ account.user, :sidebar ]) do
      account.update!(kind: :asset)
    end

    assert_equal [ "append" ], streams.map { |s| s["action"] }
    assert_equal Account.sidebar_kind_target_id("asset"), streams.first["target"]
  end

  test "changing an asset account into an expense removes it without an append" do
    account = Account.create!(user: users(:one), currency: currencies(:usd), name: "Demoted", kind: :asset)

    streams = capture_turbo_stream_broadcasts([ account.user, :sidebar ]) do
      account.update!(kind: :expense)
    end

    assert_equal [ "remove" ], streams.map { |s| s["action"] }
    assert_equal ActionView::RecordIdentifier.dom_id(account, :sidebar_item), streams.first["target"]
  end
end
