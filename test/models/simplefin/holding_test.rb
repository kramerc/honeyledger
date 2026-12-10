require "test_helper"

class Simplefin::HoldingTest < ActiveSupport::TestCase
  setup do
    @simplefin_account = simplefin_accounts(:linked_one)
  end

  test "unrealized_gain_minor is market value less cost basis" do
    holding = simplefin_holdings(:sample_fund)

    assert_equal 5120, holding.unrealized_gain_minor
  end

  test "unrealized_gain_minor can be negative" do
    holding = Simplefin::Holding.new(market_value_minor: 900, cost_basis_minor: 1000)

    assert_equal(-100, holding.unrealized_gain_minor)
  end

  test "unrealized_gain_minor is nil without a cost basis" do
    holding = Simplefin::Holding.new(market_value_minor: 900, cost_basis_minor: nil)

    assert_nil holding.unrealized_gain_minor
  end

  test "unrealized_gain_minor is nil without a market value" do
    holding = Simplefin::Holding.new(market_value_minor: nil, cost_basis_minor: 1000)

    assert_nil holding.unrealized_gain_minor
  end

  test "scales market value and cost basis to minor units with the holding currency" do
    holding = @simplefin_account.holdings.new(remote_id: "holding_btc", currency: "BTC")
    holding.market_value = "0.12345678"
    holding.cost_basis = "0.1"
    holding.save!

    assert_equal 12_345_678, holding.reload.market_value_minor
    assert_equal 10_000_000, holding.cost_basis_minor
  end

  test "falls back to the account currency when the holding currency is blank" do
    holding = @simplefin_account.holdings.new(remote_id: "holding_blank", currency: "")
    holding.market_value = "1234.565"
    holding.save!

    assert_equal currencies(:usd), holding.ledger_currency
    assert_equal 123_457, holding.reload.market_value_minor
  end

  test "falls back to the account currency when the holding currency is unknown" do
    holding = @simplefin_account.holdings.new(currency: "ZZZ")

    assert_equal @simplefin_account.ledger_currency, holding.ledger_currency
  end

  test "a missing cost basis is stored as nil" do
    holding = @simplefin_account.holdings.new(remote_id: "holding_no_basis", currency: "JPY")
    holding.market_value = "1500"
    holding.cost_basis = nil
    holding.save!

    assert_equal 1500, holding.reload.market_value_minor
    assert_nil holding.cost_basis_minor
  end

  test "keeps fractional shares and purchase price beyond currency precision" do
    holding = simplefin_holdings(:sample_fund)

    assert_equal BigDecimal("10.5"), holding.shares
    assert_equal BigDecimal("95.123456"), holding.purchase_price
  end

  test "is destroyed with its account" do
    assert_difference "Simplefin::Holding.count", -1 do
      @simplefin_account.destroy!
    end
  end
end
