require "test_helper"

class Lunchflow::RefreshJobTest < ActiveJob::TestCase
  setup do
    @lunchflow_connection = lunchflow_connections(:one)
  end

  test "refreshes specific connection when ID provided" do
    mock_client = Minitest::Mock.new

    def mock_client.accounts
      [
        {
          "id" => 201,
          "name" => "New Checking",
          "institution_name" => "Chase",
          "institution_logo" => nil,
          "provider" => "finicity",
          "currency" => "USD",
          "status" => "ACTIVE"
        }
      ]
    end

    def mock_client.balance(account_id)
      { "amount" => 1234.56, "currency" => "USD" }
    end

    def mock_client.holdings(account_id) = { holdings: [], total_value: nil, currency: nil }

    def mock_client.transactions(account_id, include_pending: false)
      [
        {
          "id" => "txn_new_1",
          "accountId" => 201,
          "amount" => -45.99,
          "currency" => "USD",
          "date" => "2026-01-15",
          "description" => "Grocery Store",
          "merchant" => "Whole Foods",
          "isPending" => false
        }
      ]
    end

    LunchflowClient.stub :new, mock_client do
      assert_difference "Lunchflow::Account.count", 1 do
        assert_difference "Lunchflow::Transaction.count", 1 do
          Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
        end
      end
    end

    @lunchflow_connection.reload
    assert_not_nil @lunchflow_connection.refreshed_at

    lf_account = Lunchflow::Account.find_by(remote_id: 201)
    assert_equal "New Checking", lf_account.name
    assert_equal "Chase", lf_account.institution_name
    assert_equal "1234.56", lf_account.balance

    lf_txn = Lunchflow::Transaction.find_by(remote_id: "txn_new_1")
    assert_equal "-45.99", lf_txn.amount
    assert_equal "Whole Foods", lf_txn.merchant
    assert_equal "Grocery Store", lf_txn.description
  end

  test "skips pending transactions with nil ID" do
    mock_client = Minitest::Mock.new

    def mock_client.accounts
      [ { "id" => 301, "name" => "Test", "institution_name" => "Bank", "provider" => "finicity", "currency" => "USD", "status" => "ACTIVE" } ]
    end

    def mock_client.balance(account_id)
      { "amount" => 100.0 }
    end

    def mock_client.holdings(account_id) = { holdings: [], total_value: nil, currency: nil }

    def mock_client.transactions(account_id, include_pending: false)
      [ { "id" => nil, "amount" => -10.0, "currency" => "USD", "date" => "2026-01-20", "description" => "Pending", "isPending" => true } ]
    end

    LunchflowClient.stub :new, mock_client do
      assert_no_difference "Lunchflow::Transaction.count" do
        Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
      end
    end
  end

  test "updates existing accounts and transactions" do
    existing_account = lunchflow_accounts(:linked_one)
    existing_transaction = lunchflow_transactions(:transaction_one)

    mock_client = Minitest::Mock.new

    def mock_client.accounts
      [ { "id" => 101, "name" => "Updated Name", "institution_name" => "Test Bank", "provider" => "finicity", "currency" => "USD", "status" => "ACTIVE" } ]
    end

    def mock_client.balance(account_id)
      { "amount" => 9999.99 }
    end

    def mock_client.holdings(account_id) = { holdings: [], total_value: nil, currency: nil }

    def mock_client.transactions(account_id, include_pending: false)
      [ { "id" => "lf_txn_1", "amount" => -100.0, "currency" => "USD", "date" => "2026-01-15", "description" => "Updated", "merchant" => "New Merchant", "isPending" => false } ]
    end

    LunchflowClient.stub :new, mock_client do
      assert_no_difference "Lunchflow::Account.count" do
        assert_no_difference "Lunchflow::Transaction.count" do
          Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
        end
      end
    end

    existing_account.reload
    assert_equal "Updated Name", existing_account.name
    assert_equal "9999.99", existing_account.balance

    existing_transaction.reload
    assert_equal "-100.0", existing_transaction.amount
    assert_equal "New Merchant", existing_transaction.merchant
  end

  test "refreshes stale connections when no ID provided" do
    @lunchflow_connection.update!(refreshed_at: 2.days.ago)
    @lunchflow_connection.mark_refresh_requested

    mock_client = Minitest::Mock.new

    def mock_client.accounts
      []
    end

    LunchflowClient.stub :new, mock_client do
      Lunchflow::RefreshJob.perform_now
    end

    @lunchflow_connection.reload
    assert @lunchflow_connection.refreshed_at > 1.minute.ago
    assert_not @lunchflow_connection.refresh_queued?
  end

  test "stores error and continues when API call fails" do
    @lunchflow_connection.mark_refresh_requested
    mock_client = Minitest::Mock.new

    def mock_client.accounts
      raise LunchflowClient::UnauthorizedError, "Active subscription required."
    end

    LunchflowClient.stub :new, mock_client do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end

    @lunchflow_connection.reload
    assert_equal "Active subscription required.", @lunchflow_connection.error
    assert_not_nil @lunchflow_connection.refreshed_at
    assert_not @lunchflow_connection.refresh_queued?
  end

  test "enqueues import jobs for linked accounts after refresh" do
    linked_lf_account = lunchflow_accounts(:linked_one)

    mock_client = Minitest::Mock.new

    def mock_client.accounts
      [
        { "id" => 101, "name" => "Test Bank Checking", "institution_name" => "Test Bank", "provider" => "finicity", "currency" => "USD", "status" => "ACTIVE" }
      ]
    end

    def mock_client.balance(account_id)
      { "amount" => 2500.0, "currency" => "USD" }
    end

    def mock_client.holdings(account_id) = { holdings: [], total_value: nil, currency: nil }

    def mock_client.transactions(account_id, include_pending: false)
      []
    end

    LunchflowClient.stub :new, mock_client do
      assert_enqueued_with(job: Lunchflow::ImportTransactionsJob, args: [ { lunchflow_account_id: linked_lf_account.id } ]) do
        Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
      end
    end
  end

  test "does not enqueue import jobs for unlinked accounts after refresh" do
    AccountSource.where(sourceable_type: "Lunchflow::Account").destroy_all

    mock_client = Minitest::Mock.new

    def mock_client.accounts
      [
        { "id" => 102, "name" => "Test Bank Savings", "institution_name" => "Test Bank", "provider" => "finicity", "currency" => "USD", "status" => "ACTIVE" }
      ]
    end

    def mock_client.balance(account_id)
      { "amount" => 10000.0, "currency" => "USD" }
    end

    def mock_client.holdings(account_id) = { holdings: [], total_value: nil, currency: nil }

    def mock_client.transactions(account_id, include_pending: false)
      []
    end

    LunchflowClient.stub :new, mock_client do
      assert_no_enqueued_jobs(only: Lunchflow::ImportTransactionsJob) do
        Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
      end
    end
  end

  test "sets last_seen_at on accounts that appear in the response" do
    mock_client = Minitest::Mock.new

    def mock_client.accounts
      [ { "id" => 501, "name" => "Seen", "institution_name" => "Bank", "provider" => "finicity", "currency" => "USD", "status" => "ACTIVE" } ]
    end

    def mock_client.balance(account_id)
      { "amount" => 1.0, "currency" => "USD" }
    end

    def mock_client.holdings(account_id) = { holdings: [], total_value: nil, currency: nil }

    def mock_client.transactions(account_id, include_pending: false)
      []
    end

    travel_to Time.zone.local(2026, 4, 27, 12, 0, 0) do
      LunchflowClient.stub :new, mock_client do
        Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
      end

      seen_account = Lunchflow::Account.find_by(remote_id: 501)
      assert_equal Time.current, seen_account.last_seen_at
    end
  end

  test "does not bump last_seen_at on accounts absent from the response" do
    stale_account = Lunchflow::Account.create!(
      connection: @lunchflow_connection,
      remote_id: 502,
      last_seen_at: 3.days.ago
    )
    original_last_seen = stale_account.last_seen_at

    mock_client = Minitest::Mock.new

    def mock_client.accounts
      []
    end

    LunchflowClient.stub :new, mock_client do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end

    stale_account.reload
    assert_in_delta original_last_seen, stale_account.last_seen_at, 1.second
  end

  test "uses the same timestamp for account last_seen_at and connection refreshed_at" do
    mock_client = Minitest::Mock.new

    def mock_client.accounts
      [ { "id" => 503, "name" => "Sync", "institution_name" => "Bank", "provider" => "finicity", "currency" => "USD", "status" => "ACTIVE" } ]
    end

    def mock_client.balance(account_id)
      { "amount" => 1.0, "currency" => "USD" }
    end

    def mock_client.holdings(account_id) = { holdings: [], total_value: nil, currency: nil }

    def mock_client.transactions(account_id, include_pending: false)
      []
    end

    LunchflowClient.stub :new, mock_client do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end

    @lunchflow_connection.reload
    synced_account = Lunchflow::Account.find_by(remote_id: 503)
    assert_equal @lunchflow_connection.refreshed_at, synced_account.last_seen_at
  end

  test "bumps last_seen_at even when per-account balance fetch fails" do
    existing_account = lunchflow_accounts(:linked_one)
    existing_account.update!(last_seen_at: 3.days.ago)
    original_last_seen = existing_account.last_seen_at

    mock_client = Object.new

    def mock_client.accounts
      [ { "id" => 101, "name" => "Test Bank Checking", "institution_name" => "Test Bank", "provider" => "finicity", "currency" => "USD", "status" => "ACTIVE" } ]
    end

    def mock_client.balance(account_id)
      raise LunchflowClient::Error, "Balance fetch failed"
    end

    def mock_client.holdings(account_id) = { holdings: [], total_value: nil, currency: nil }

    def mock_client.transactions(account_id, include_pending: false)
      []
    end

    LunchflowClient.stub :new, mock_client do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end

    existing_account.reload
    assert existing_account.last_seen_at > original_last_seen,
      "expected last_seen_at to be bumped despite balance failure"
    assert_equal @lunchflow_connection.reload.refreshed_at, existing_account.last_seen_at
  end

  test "continues to next account when one account fails" do
    mock_client = Object.new

    def mock_client.accounts
      [
        { "id" => 401, "name" => "Failing Account", "institution_name" => "Bank A", "provider" => "finicity", "currency" => "USD", "status" => "ACTIVE" },
        { "id" => 402, "name" => "Working Account", "institution_name" => "Bank B", "provider" => "finicity", "currency" => "USD", "status" => "ACTIVE" }
      ]
    end

    def mock_client.balance(account_id)
      raise LunchflowClient::Error, "Balance fetch failed" if account_id == 401
      { "amount" => 500.0, "currency" => "USD" }
    end

    def mock_client.holdings(account_id) = { holdings: [], total_value: nil, currency: nil }

    def mock_client.transactions(account_id, include_pending: false)
      []
    end

    LunchflowClient.stub :new, mock_client do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end

    # The working account was saved despite the first one failing
    assert Lunchflow::Account.exists?(remote_id: 402)

    # Connection still updated successfully
    @lunchflow_connection.reload
    assert_nil @lunchflow_connection.error
    assert_not_nil @lunchflow_connection.refreshed_at
  end

  test "does not request pending transactions from the API" do
    mock_client = Minitest::Mock.new

    def mock_client.accounts
      [ { "id" => 501, "name" => "Checking", "currency" => "USD", "status" => "ACTIVE" } ]
    end

    def mock_client.balance(account_id)
      { "amount" => 100.0, "currency" => "USD" }
    end

    def mock_client.include_pending_calls = @include_pending_calls ||= []

    def mock_client.holdings(account_id) = { holdings: [], total_value: nil, currency: nil }

    def mock_client.transactions(account_id, include_pending: false)
      include_pending_calls << include_pending
      []
    end

    LunchflowClient.stub :new, mock_client do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end

    # Pending transactions are excluded from the ledger for now; the refresh must
    # not opt into them via include_pending.
    assert_equal [ false ], mock_client.include_pending_calls
  end

  test "a refresh with no upstream changes writes no transactions" do
    client = stub_lunchflow_client(balance: 2500.0, transactions: [ api_transaction(amount: -75.0) ])

    LunchflowClient.stub :new, client do
      perform_enqueued_jobs { Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id) }
    end
    lunchflow_transaction = lunchflow_transactions(:transaction_one).reload
    ledger_transaction = lunchflow_transaction.ledger_transactions.first!
    mirror_state = [ lunchflow_transaction.synced_at, lunchflow_transaction.updated_at ]
    ledger_state = [ ledger_transaction.synced_at, ledger_transaction.updated_at ]

    travel 1.hour
    LunchflowClient.stub :new, client do
      perform_enqueued_jobs { Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id) }
    end

    lunchflow_transaction.reload
    ledger_transaction.reload
    assert_equal mirror_state, [ lunchflow_transaction.synced_at, lunchflow_transaction.updated_at ]
    assert_equal ledger_state, [ ledger_transaction.synced_at, ledger_transaction.updated_at ]
  end

  test "a refresh that changes a transaction advances synced_at and re-syncs the ledger" do
    LunchflowClient.stub :new, stub_lunchflow_client(balance: 2500.0, transactions: [ api_transaction(amount: -75.0) ]) do
      perform_enqueued_jobs { Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id) }
    end
    lunchflow_transaction = lunchflow_transactions(:transaction_one).reload
    first_synced_at = lunchflow_transaction.synced_at

    travel 1.hour
    LunchflowClient.stub :new, stub_lunchflow_client(balance: 2500.0, transactions: [ api_transaction(amount: -80.0) ]) do
      perform_enqueued_jobs { Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id) }
    end

    lunchflow_transaction.reload
    assert_operator lunchflow_transaction.synced_at, :>, first_synced_at
    assert_equal 8000, lunchflow_transaction.ledger_transactions.first!.amount_minor
  end

  test "stamps balance_changed_at only when the balance moves" do
    account = lunchflow_accounts(:linked_one)
    assert_nil account.balance_changed_at

    LunchflowClient.stub :new, stub_lunchflow_client(balance: 2500.0) do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end
    first_changed_at = account.reload.balance_changed_at
    assert_equal @lunchflow_connection.reload.refreshed_at, first_changed_at

    travel 1.hour
    LunchflowClient.stub :new, stub_lunchflow_client(balance: 2500.0) do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end
    assert_equal first_changed_at, account.reload.balance_changed_at

    travel 1.hour
    LunchflowClient.stub :new, stub_lunchflow_client(balance: 2600.0) do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end
    account.reload
    assert_equal "2600.0", account.balance
    assert_operator account.balance_changed_at, :>, first_changed_at
    assert_equal @lunchflow_connection.reload.refreshed_at, account.balance_changed_at
  end

  test "replaces the account's holdings snapshot" do
    account = lunchflow_accounts(:linked_one)
    seed_holding(account)
    holdings = {
      holdings: [
        api_holding(symbol: "SFA", quantity: "10.5", value: "1050.25", cost_basis: "900.10"),
        api_holding(symbol: "SFB", quantity: "3", value: "300")
      ],
      total_value: BigDecimal("1350.25"),
      currency: "USD"
    }

    LunchflowClient.stub :new, stub_lunchflow_client(balance: 2500.0, holdings: holdings) do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end

    account.reload
    assert_equal BigDecimal("1350.25"), account.holdings_total_value
    assert_equal %w[SFA SFB], account.holdings.order(:symbol).pluck(:symbol)
    first_holding = account.holdings.find_by!(symbol: "SFA")
    assert_equal BigDecimal("10.5"), first_holding.shares
    assert_equal 105025, first_holding.market_value_minor
    assert_equal 90010, first_holding.cost_basis_minor
    assert_equal "000000000", first_holding.cusip
    assert_equal({ "id" => "provider-SFA" }, first_holding.raw)
    assert_nil account.holdings.find_by!(symbol: "SFB").cost_basis_minor
  end

  test "an empty holdings array clears the snapshot" do
    account = lunchflow_accounts(:linked_one)
    seed_holding(account)

    LunchflowClient.stub :new, stub_lunchflow_client(balance: 2500.0, holdings: { holdings: [], total_value: BigDecimal("0"), currency: "USD" }) do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end

    account.reload
    assert_empty account.holdings
    assert_nil account.holdings_total_value
  end

  test "holdings not supported clears the snapshot without touching the connection error" do
    account = lunchflow_accounts(:linked_one)
    seed_holding(account)
    # The client turns a 501 into this shape.
    not_supported = { holdings: [], total_value: nil, currency: nil }

    LunchflowClient.stub :new, stub_lunchflow_client(balance: 2500.0, holdings: not_supported) do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end

    account.reload
    assert_empty account.holdings
    assert_nil account.holdings_total_value
    assert_nil @lunchflow_connection.reload.error
  end

  test "a holding in an unknown currency keeps the previous snapshot" do
    account = lunchflow_accounts(:linked_one)
    seed_holding(account)
    holdings = { holdings: [ api_holding(symbol: "SFA", quantity: "1", value: "10", currency: "XYZ") ], total_value: BigDecimal("10"), currency: "XYZ" }

    LunchflowClient.stub :new, stub_lunchflow_client(balance: 2600.0, holdings: holdings) do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end

    account.reload
    assert_equal [ "OLD" ], account.holdings.pluck(:symbol)
    assert_equal BigDecimal("10"), account.holdings_total_value
    assert_equal "2600.0", account.balance
  end

  test "a holdings error keeps the snapshot while balance and transactions still refresh" do
    account = lunchflow_accounts(:linked_one)
    seed_holding(account)
    failure = LunchflowClient::Error.new("Holdings fetch failed")

    LunchflowClient.stub :new, stub_lunchflow_client(balance: 2600.0, transactions: [ api_transaction(amount: -80.0) ], holdings: failure) do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end

    account.reload
    assert_equal [ "OLD" ], account.holdings.pluck(:symbol)
    assert_equal BigDecimal("10"), account.holdings_total_value
    assert_equal "2600.0", account.balance
    assert_equal "-80.0", lunchflow_transactions(:transaction_one).reload.amount
    assert_nil @lunchflow_connection.reload.error
  end

  test "a holdings change alone broadcasts the linked account's summary header, once" do
    refresh = lambda do |total_value|
      holdings = { holdings: [ api_holding(symbol: "SFA", quantity: "1", value: "300") ], total_value: BigDecimal(total_value), currency: "USD" }
      LunchflowClient.stub :new, stub_lunchflow_client(balance: "2500.00", holdings: holdings) do
        Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
      end
    end
    stream = [ accounts(:lunchflow_linked_asset), :summary ]

    assert_turbo_stream_broadcasts(stream, count: 1) { refresh.call("300") }
    # The rows are recreated with new ids, but nothing shown differs.
    assert_empty capture_turbo_stream_broadcasts(stream) { refresh.call("300") }
    assert_turbo_stream_broadcasts(stream, count: 1) { refresh.call("301") }
  end

  test "a balance and holdings change together broadcast one header drawn from both" do
    holdings = { holdings: [ api_holding(symbol: "SFA", quantity: "1", value: "600") ], total_value: BigDecimal("600"), currency: "USD" }

    streams = capture_turbo_stream_broadcasts([ accounts(:lunchflow_linked_asset), :summary ]) do
      LunchflowClient.stub :new, stub_lunchflow_client(balance: "1000.00", holdings: holdings) do
        Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
      end
    end

    assert_equal 1, streams.size
    assert_includes streams.first.at("template").inner_html, "$400.00 cash, $600.00 investments"
  end

  test "a holdings total in another currency is not stored, so the positions are summed" do
    account = lunchflow_accounts(:linked_one)
    holdings = { holdings: [ api_holding(symbol: "SFA", quantity: "1", value: "600") ], total_value: BigDecimal("550"), currency: "EUR" }

    LunchflowClient.stub :new, stub_lunchflow_client(balance: "1000.00", holdings: holdings) do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end

    assert_nil account.reload.holdings_total_value
    assert_equal 60_000, account.cash_split.investments_minor
  end

  test "a holdings total that names no currency is taken to be in the account's" do
    holdings = { holdings: [ api_holding(symbol: "SFA", quantity: "1", value: "600") ], total_value: BigDecimal("601"), currency: nil }

    LunchflowClient.stub :new, stub_lunchflow_client(balance: "1000.00", holdings: holdings) do
      Lunchflow::RefreshJob.perform_now(@lunchflow_connection.id)
    end

    assert_equal BigDecimal("601"), lunchflow_accounts(:linked_one).reload.holdings_total_value
  end

  private

    # A client serving the linked_one fixture account (remote_id 101).
    # holdings: the LunchflowClient#holdings return value, or an exception to raise.
    def stub_lunchflow_client(balance:, transactions: [], holdings: { holdings: [], total_value: nil, currency: nil })
      client = Object.new
      client.define_singleton_method(:accounts) do
        [ { "id" => 101, "name" => "Test Bank Checking", "institution_name" => "Test Bank", "provider" => "finicity", "currency" => "USD", "status" => "ACTIVE" } ]
      end
      client.define_singleton_method(:balance) { |_account_id| { "amount" => balance, "currency" => "USD" } }
      client.define_singleton_method(:transactions) { |_account_id, include_pending: false| transactions }
      client.define_singleton_method(:holdings) do |_account_id|
        raise holdings if holdings.is_a?(Exception)
        holdings
      end
      client
    end

    def api_holding(symbol:, quantity:, value:, cost_basis: nil, currency: "USD")
      {
        "security" => { "name" => "Sample Fund #{symbol}", "currency" => currency, "tickerSymbol" => symbol, "figi" => nil, "cusp" => "000000000", "isin" => nil },
        "quantity" => BigDecimal(quantity),
        "price" => BigDecimal(value) / BigDecimal(quantity),
        "value" => BigDecimal(value),
        "costBasis" => cost_basis && BigDecimal(cost_basis),
        "currency" => currency,
        "raw" => { "id" => "provider-#{symbol}" }
      }
    end

    def seed_holding(account)
      account.holdings.create!(symbol: "OLD", name: "Old Sample Fund", currency: "USD", shares: 1, price: 10, market_value_minor: 1000)
      account.update!(holdings_total_value: BigDecimal("10"))
    end

    def api_transaction(amount:)
      { "id" => "lf_txn_1", "amount" => amount, "currency" => "USD", "date" => "2026-01-15", "description" => "Coffee Shop Purchase", "merchant" => "Sample Vendor", "isPending" => false }
    end
end
