# Builds the demo user behind `bin/rails demo:seed`: a made-up ledger to look
# at in development, including a brokerage account with positions.
#
# Every run deletes the demo user and builds it again, so the result never
# depends on what was there before. The history is five monthly cycles that end
# within the last few days: only its dates move with the clock, while the
# descriptions, amounts, row counts, and balances are always the same.
#
# In lib/dev, so it is never autoloaded; the rake task and the login page's helper
# require it.
class DemoData
  class Error < StandardError; end

  EMAIL = "demo@example.com"
  PASSWORD = "password123"
  # The passkey user handle, normally random. A fixed one marks the user as
  # created here, so a real sign-up with the demo email is never deleted.
  WEBAUTHN_ID = "aG9uZXlsZWRnZXItZGVtby11c2Vy" # "honeyledger-demo-user" in Base64
  # The .invalid domain never resolves (RFC 2606), so refreshing this
  # connection fails without reaching any API and leaves the positions alone.
  SIMPLEFIN_URL = "https://demo-user:not-a-real-password@simplefin.invalid/simplefin"

  CYCLES = 5

  CATEGORIES = {
    "Income" => "💼", "Housing" => "🏠", "Groceries" => "🛒", "Dining" => "🍽️", "Transport" => "🚗",
    "Utilities" => "💡", "Entertainment" => "🎬", "Shopping" => "🛍️"
  }.freeze

  IMPORT_RULES = {
    "sample grocer" => "Sample Grocer", "example fuel" => "Example Fuel", "streaming" => "Sample Streaming"
  }.freeze

  # symbol, name, shares, purchase price, market value, cost basis
  HOLDINGS = [
    [ "DEMO-TM", "Sample Total Market Index Fund", "148.3275", "82.50", "14609.52", "12237.02" ],
    [ "DEMO-IX", "Example International Index Fund", "210.75", "31.20", "7081.20", "6575.40" ],
    [ "DEMO-BD", "Sample Bond Market Fund", "95", "51.00", "4617.00", "4845.00" ],
    [ "DEMO-CO", "Test Widget Company", "12.5", "140.00", "2312.50", "1750.00" ]
  ].freeze

  # Creates the demo user, replacing the one an earlier run left, and returns it.
  # All or nothing: a failure leaves the previous demo user as it was.
  def self.seed(now: Time.current)
    raise Error, "Demo data is for development only, not #{Rails.env}." unless Rails.env.development?

    # Every row would otherwise redraw its accounts for open pages, which this
    # process can't reach in development anyway. Suppressed on Account itself,
    # which sends them all: Turbo keeps the flag per class, not inherited.
    Account.suppressing_turbo_broadcasts do
      ApplicationRecord.transaction do
        delete_demo_user
        new(now: now).build
      end
    end
  end

  # The demo user's login, or nil when there is none: not seeded, or the email
  # belongs to someone who signed up with it.
  def self.credentials
    { email: EMAIL, password: PASSWORD } if User.exists?(email: EMAIL, webauthn_id: WEBAUTHN_ID)
  end

  # Ordered so that nothing still references a row when it goes. User#destroy
  # alone fails, because accounts refuse to go while they have transactions.
  def self.delete_demo_user
    user = User.find_by(email: EMAIL)
    return if user.nil?

    unless user.webauthn_id == WEBAUTHN_ID
      raise Error, "#{EMAIL} already exists and was not created by this task, so it was left alone. " \
                   "Change its email or delete it, then run this again."
    end

    user.csv_imports.destroy_all
    user.simplefin_connection&.destroy!
    user.lunchflow_connection&.destroy!
    user.blockchain_connections.destroy_all
    transactions = Transaction.where(user: user)
    TransactionSource.where(transaction_id: transactions.select(:id)).delete_all
    transactions.delete_all
    # Reloaded so no association loaded above is stale.
    User.find(user.id).destroy!
  end
  private_class_method :delete_demo_user

  def initialize(now:)
    @now = now
    @start = now.beginning_of_day - CYCLES.months
    @random = Random.new(42)
    @usd = currency("USD")
    @eur = currency("EUR")
  end

  def build
    @user = User.create!(email: EMAIL, password: PASSWORD, webauthn_id: WEBAUTHN_ID)
    @categories = CATEGORIES.to_h { |name, icon| [ name, @user.categories.create!(name: name, icon: icon) ] }
    @counterparts = Hash.new do |accounts, (name, kind)|
      accounts[[ name, kind ]] = @user.accounts.create!(name: name, kind: kind, currency: @usd)
    end

    open_accounts
    CYCLES.times { |cycle| add_cycle(cycle) }
    # The amount is what arrived in EUR; the FX amount is what left in USD.
    add(2, 15, "Travel money exchange", "500.00", @checking, @travel, fx_amount: "545.00", fx_currency: @usd)
    add_import_rules
    add_positions
    @user
  end

  private

    def currency(code)
      Currency.find_by(code: code) || raise(Error, "The #{code} currency is missing. Run bin/rails db:seed first.")
    end

    def open_accounts
      @checking = open_account("Everyday Checking", :asset, "4200.00")
      @savings = open_account("Emergency Savings", :asset, "12500.00")
      @travel = open_account("Travel Fund (EUR)", :asset, "300.00", currency: @eur)
      @brokerage = open_account("Example Brokerage", :asset, "1250.00")
      @card = open_account("Rewards Credit Card", :liability, "-640.25")
      @loan = open_account("Car Loan", :liability, "-9800.00")
    end

    def open_account(name, kind, opening_balance, currency: @usd)
      @user.accounts.create!(name: name, kind: kind, currency: currency,
        opening_balance_amount: opening_balance, opening_balance_transacted_at: @start)
    end

    def add_cycle(cycle)
      [ 1, 15 ].each { |day| add(cycle, day, "Sample Employer payroll", "2650.00", revenue("Sample Employer"), @checking, category: "Income") }
      add(cycle, 2, "Monthly rent", "1650.00", @checking, expense("Example Property Rentals"), category: "Housing")
      add(cycle, 3, "Transfer to savings", "400.00", @checking, @savings)
      add(cycle, 5, "Car loan payment", "310.00", @checking, @loan)
      spend(cycle, 8, "Example Power & Water", 85.0..160.0, category: "Utilities", from: @checking)
      add(cycle, 9, "Brokerage contribution", "250.00", @checking, @brokerage)
      add(cycle, 10, "Internet service", "65.00", @checking, expense("Sample Internet"), category: "Utilities")
      add(cycle, 12, "Streaming subscription", "15.99", @card, expense("Sample Streaming"), category: "Entertainment")
      [ 4, 11, 18, 25 ].each { |day| spend(cycle, day, "Sample Grocer", 55.0..135.0, category: "Groceries") }
      [ 6, 13, 21, 27 ].each do |day|
        spend(cycle, day, [ "Example Cafe", "Sample Pizzeria", "Test Noodle Bar" ].sample(random: @random), 9.0..58.0, category: "Dining")
      end
      [ 7, 20 ].each { |day| spend(cycle, day, "Example Fuel", 32.0..54.0, category: "Transport") }
      spend(cycle, 17, "Sample Outfitters", 25.0..180.0, category: "Shopping")
      spend(cycle, 19, "Test Cinema", 14.0..40.0, category: "Entertainment")
      add(cycle, 22, "Credit card payment", "650.00", @checking, @card)
      add(cycle, 26, "Fund dividends", random_amount(20.0..45.0), revenue("Brokerage Dividends"), @brokerage, category: "Income")
      add(cycle, 28, "Savings interest", random_amount(18.0..26.0), revenue("Savings Interest"), @savings, category: "Income")
    end

    def spend(cycle, day, vendor, range, category:, from: @card)
      add(cycle, day, vendor, random_amount(range), from, expense(vendor), category: category)
    end

    # Days stop at 28, so a cycle fits in any month and the last one ends
    # before today. Its final few rows are left uncleared.
    def add(cycle, day, description, amount, source, destination, category: nil, **attributes)
      transacted_at = @start + cycle.months + (day - 1).days + 12.hours
      pending = cycle == CYCLES - 1 && day >= 26
      @user.transactions.create!(transacted_at: transacted_at, cleared_at: (transacted_at unless pending),
        description: description, amount: amount, src_account: source, dest_account: destination,
        category: category && @categories.fetch(category), **attributes)
    end

    def random_amount(range)
      @random.rand(range).round(2).to_s
    end

    def expense(name)
      @counterparts[[ name, :expense ]]
    end

    def revenue(name)
      @counterparts[[ name, :revenue ]]
    end

    def add_import_rules
      IMPORT_RULES.each_with_index do |(pattern, account_name), priority|
        @user.import_rules.create!(match_pattern: pattern, match_type: :contains, priority: priority, account: expense(account_name))
      end
    end

    # Positions belong to an aggregator account, never to the ledger, so the
    # brokerage's ledger balance is its cash alone. The aggregator reports cash
    # plus positions.
    def add_positions
      connection = Simplefin::Connection.new(user: @user, demo: true, url: SIMPLEFIN_URL, refreshed_at: @now)
      connection.save!

      cash = @brokerage.reload.balance_minor.to_d / 100
      investments = HOLDINGS.sum { |*, market_value, _cost_basis| market_value.to_d }
      simplefin_account = connection.accounts.create!(
        remote_id: "demo-brokerage", conn_id: "demo-connection", name: "Sample Investment Account",
        org: { "name" => "Example Investments" }, currency: "USD", balance: (cash + investments).to_s("F"),
        available_balance: cash.to_s("F"), balance_date: @now, last_seen_at: @now
      )
      HOLDINGS.each do |symbol, name, shares, purchase_price, market_value, cost_basis|
        simplefin_account.holdings.create!(remote_id: symbol, symbol: symbol, name: name, currency: "USD", shares: shares,
          purchase_price: purchase_price, market_value: market_value, cost_basis: cost_basis, last_seen_at: @now)
      end

      # insert! skips the callback that enqueues an import: there are no
      # SimpleFIN transactions to import here.
      AccountSource.insert!({ account_id: @brokerage.id, sourceable_type: "Simplefin::Account", sourceable_id: simplefin_account.id })
    end
end
