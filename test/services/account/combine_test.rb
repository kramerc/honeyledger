require "test_helper"

class Account::CombineTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @currency = currencies(:usd)
    @bank = accounts(:asset_account)

    @lunch = create_account("Sample Person Mobile Payment 🍔", :expense)
    @movie = create_account("Sample Person Mobile Payment 🎬", :expense)
    @pizza = create_account("Sample Person Mobile Payment 🍕", :revenue)
    @taxi = create_account("Sample Person Mobile Payment 🚕", :revenue)

    pay(@lunch, 1000)
    pay(@movie, 2000)
    pay(@movie, 300)
    receive(@pizza, 700)
    receive(@taxi, 800)
    receive(@taxi, 50)
    @accounts = [ @lunch, @movie, @pizza, @taxi ]
    @bank_balance = @bank.reload.balance_minor
  end

  test "keeps one expense and one revenue account of the chosen name" do
    assert combine(name: " Sample Person ").call

    expense, revenue = party_accounts
    assert_equal [ "expense", "Sample Person", 3300 ], [ expense.kind, expense.name, expense.balance_minor ]
    assert_equal [ "revenue", "Sample Person", -1550 ], [ revenue.kind, revenue.name, revenue.balance_minor ]
    assert_equal 2, party_accounts.size
    assert_equal @bank_balance, @bank.reload.balance_minor
  end

  test "keeps the busiest account of each kind" do
    combine.call

    assert_equal [ @movie.id, @taxi.id ], party_accounts.map(&:id)
  end

  test "counts transactions with the same number of queries however many accounts there are" do
    counts = [ @accounts.first(2), @accounts ].map do |accounts|
      queries = []
      ActiveSupport::Notifications.subscribed(->(*, payload) { queries << payload[:sql] if payload[:sql].start_with?("SELECT COUNT(*)") && payload[:sql].include?("GROUP BY") }, "sql.active_record") do
        combine(accounts: accounts, name: "Sample Person #{accounts.size}").call
      end
      queries.size
    end

    assert_equal [ 2, 2 ], counts
  end

  test "keeps the account that already has the name" do
    @lunch.update!(name: "sample person")

    combine.call

    assert_equal [ @lunch.id, @taxi.id ], party_accounts.map(&:id)
    assert_equal "Sample Person", @lunch.reload.name
  end

  test "folds everything into one expense account when money in is a refund" do
    assert combine(money_in: "refund").call

    assert_equal [ @movie.id ], party_accounts.map(&:id)
    assert_equal 3300 - 1550, @movie.reload.balance_minor
    assert_equal 3, @movie.src_transactions.count
    assert_equal @bank_balance, @bank.reload.balance_minor
  end

  test "keeps the kind when only one is selected, whatever money in says" do
    assert combine(accounts: [ @pizza, @taxi ], money_in: "refund").call

    assert_equal "revenue", @taxi.reload.kind
    assert_not Account.exists?(@pizza.id)
    assert Account.exists?(@lunch.id)
  end

  test "only renames when each kind has one account" do
    assert_no_difference -> { Account.count } do
      assert combine(accounts: [ @lunch, @pizza ]).call
    end
    assert_equal [ "Sample Person" ], [ @lunch, @pizza ].map { |account| account.reload.name }.uniq
  end

  test "reuses the name of an account that is merged away" do
    revenue_name = @pizza.name
    assert combine(name: revenue_name, money_in: "refund").call
    assert_equal revenue_name, @movie.reload.name
  end

  test "adds an import rule that new imports follow" do
    assert combine(money_in: "refund", import_text: " Sample Person ").call

    rule = @user.import_rules.find_by!(match_pattern: "Sample Person")
    assert rule.contains?
    assert_equal @movie, rule.account
    assert_equal rule, @user.import_rules.for_description("Sample Person Mobile Payment 🎂").first
  end

  test "adds no import rule unless asked" do
    assert_no_difference(-> { ImportRule.count }) { combine(money_in: "refund").call }
  end

  test "accepts an import rule that already leads to the combined account" do
    @user.import_rules.create!(match_type: :contains, match_pattern: "sample person", account: @lunch)

    assert_no_difference -> { ImportRule.count } do
      assert combine(money_in: "refund", import_text: "Sample Person").call
    end
    assert_equal @movie, @user.import_rules.find_by!(match_pattern: "sample person").account
  end

  test "changes nothing when the import text belongs to another rule" do
    @user.import_rules.create!(match_type: :contains, match_pattern: "Sample Person", account: accounts(:expense_account))

    assert_refused(/already exists/, money_in: "refund", import_text: "Sample Person")
  end

  test "changes nothing when an unselected account has the name" do
    create_account("sample person", :revenue)

    # The expense side is combined first, so this also covers undoing it.
    assert_refused(/Another revenue account is already named/)
  end

  test "changes nothing when a merge fails" do
    Account.stub_any_instance(:reset_balance, -> { raise ActiveRecord::RecordNotDestroyed.new("boom") }) do
      assert_refused(/boom/)
    end
  end

  test "changes nothing when the name is reserved" do
    assert_refused(/reserved/, name: "Opening Balance")
  end

  test "reports a name taken while combining" do
    service = combine
    Account.stub_any_instance(:update!, ->(*) { raise ActiveRecord::RecordNotUnique.new("taken") }) do
      assert_not service.call
    end
    assert_match(/Try again/, service.errors.first)
  end

  test "rejects import text when both kinds are kept" do
    assert_refused(/money in counts as refunds/, import_text: "Sample Person")
  end

  test "rejects missing or unknown input" do
    assert_refused("Enter a name", name: " ")
    assert_refused("Enter the text new imports must contain", money_in: "refund", import_text: " ")
    assert_refused("Choose what money in counts as", money_in: "other")
    assert_refused("Select at least two accounts to combine", accounts: [ @lunch ])
    assert_refused("Select at least two accounts to combine", accounts: [])
  end

  test "rejects accounts that can't be combined" do
    assert_refused("Only expense and revenue accounts can be combined", accounts: [ @lunch, @bank ])

    euro = create_account("Sample Person EUR", :expense, currency: currencies(:eur))
    assert_refused("All accounts must use the same currency", accounts: [ @lunch, euro ])

    theirs = create_account("Theirs", :expense, user: users(:two))
    assert_refused("All accounts must belong to you", accounts: [ @lunch, theirs ])
  end

  private

    def create_account(name, kind, user: @user, currency: @currency)
      Account.create!(user: user, name: name, kind: kind, currency: currency)
    end

    def pay(account, amount_minor)
      Transaction.create!(user: @user, src_account: @bank, dest_account: account, amount_minor: amount_minor, currency: @currency, transacted_at: 1.day.ago)
    end

    def receive(account, amount_minor)
      Transaction.create!(user: @user, src_account: account, dest_account: @bank, amount_minor: amount_minor, currency: @currency, transacted_at: 1.day.ago)
    end

    def combine(**options)
      Account::Combine.new(**{ accounts: @accounts, name: "Sample Person", user: @user }.merge(options))
    end

    def party_accounts
      Account.where(id: @accounts.map(&:id)).order(:kind).to_a
    end

    def assert_refused(message, **options)
      state = -> { [ Account.order(:id).pluck(:id, :name, :balance_minor), Transaction.order(:id).pluck(:src_account_id, :dest_account_id), ImportRule.order(:id).pluck(:id, :account_id) ] }
      before = state.call
      service = combine(**options)

      assert_not service.call
      assert service.errors.any? { |error| message === error }, service.errors.inspect
      assert_equal before, state.call
    end
end
