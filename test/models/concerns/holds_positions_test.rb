require "test_helper"

class HoldsPositionsTest < ActiveSupport::TestCase
  setup do
    @simplefin_account = simplefin_accounts(:linked_one)
    @simplefin_account.update!(balance: "1200.00")
    @lunchflow_account = lunchflow_accounts(:linked_one)
  end

  test "cash_split takes the holdings' market value out of the reported balance" do
    split = @simplefin_account.cash_split

    assert_equal 15_000, split.cash_minor
    assert_equal 105_000, split.investments_minor
    assert_equal currencies(:usd), split.currency
  end

  test "cash is negative when the holdings are worth more than the balance" do
    @simplefin_account.update!(balance: "1000.00")

    assert_equal(-5_000, @simplefin_account.cash_split.cash_minor)
  end

  test "cash_split uses Lunch Flow's reported holdings total" do
    add_lunchflow_holding(market_value_minor: 100_000)
    @lunchflow_account.update!(holdings_total_value: "1000.50")

    split = @lunchflow_account.cash_split

    assert_equal 100_050, split.investments_minor
    assert_equal 149_950, split.cash_minor
  end

  test "cash_split sums Lunch Flow's holdings when no total was reported" do
    add_lunchflow_holding(market_value_minor: 100_000)
    add_lunchflow_holding(market_value_minor: 50_000)

    assert_equal 150_000, @lunchflow_account.cash_split.investments_minor
  end

  test "cash_split is nil without holdings or a balance" do
    assert_nil @lunchflow_account.cash_split

    @simplefin_account.balance = ""
    assert_nil @simplefin_account.cash_split
  end

  test "cash_split is nil when a holding is priced in another currency" do
    simplefin_holdings(:sample_fund).update!(currency: "EUR")

    assert_nil @simplefin_account.cash_split
  end

  test "cash_split is nil when the reported currency is unknown" do
    @simplefin_account.update!(currency: "ZZZ")

    assert_nil @simplefin_account.cash_split
  end

  test "positions puts the largest holding first" do
    add_lunchflow_holding(name: "Small Fund", market_value_minor: 100)
    add_lunchflow_holding(name: "Large Fund", market_value_minor: 900)

    assert_equal [ "Large Fund", "Small Fund" ], @lunchflow_account.positions.map(&:name)
  end

  test "a source that mirrors no holdings has no positions and no split" do
    wallet = Blockchain::Account.new

    assert_empty wallet.positions
    assert_nil wallet.cash_split
  end

  test "hold_summary_broadcasts still broadcasts what was saved when the block raises" do
    assert_turbo_stream_broadcasts([ accounts(:linked_asset), :summary ], count: 1) do
      assert_raises(RuntimeError) do
        @simplefin_account.hold_summary_broadcasts do
          @simplefin_account.update!(balance: "1300.00")
          raise "holdings failed"
        end
      end
    end
  end

  test "hold_summary_broadcasts sends nothing when nothing shown changed" do
    streams = capture_turbo_stream_broadcasts([ accounts(:linked_asset), :summary ]) do
      @simplefin_account.hold_summary_broadcasts { @simplefin_account.update!(last_seen_at: Time.current) }
    end

    assert_empty streams
  end

  private

    def add_lunchflow_holding(market_value_minor:, name: "Sample Fund")
      @lunchflow_account.holdings.create!(name: name, currency: "USD", shares: 1, market_value_minor: market_value_minor)
    end
end
