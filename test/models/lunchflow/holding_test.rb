require "test_helper"

class Lunchflow::HoldingTest < ActiveSupport::TestCase
  setup do
    @lunchflow_account = lunchflow_accounts(:linked_one)
  end

  test "unrealized_gain_minor is market value minus cost basis" do
    holding = Lunchflow::Holding.new(market_value_minor: 120_050, cost_basis_minor: 100_000)

    assert_equal 20_050, holding.unrealized_gain_minor
  end

  test "unrealized_gain_minor is nil without a cost basis" do
    holding = Lunchflow::Holding.new(market_value_minor: 120_050, cost_basis_minor: nil)

    assert_nil holding.unrealized_gain_minor
  end

  test "minor-unit columns keep values past the integer type's string limit" do
    large_amount = "123456789012345678901234567890"
    holding = @lunchflow_account.holdings.create!(name: "Sample Fund", currency: "ETH", shares: 1, market_value_minor: large_amount)

    assert_equal large_amount.to_i, holding.reload.market_value_minor
  end

  test "attributes_from_api scales amounts with the holding currency's decimal places" do
    attributes = Lunchflow::Holding.attributes_from_api(api_holding(currency: "JPY", value: "15000", cost_basis: "12000.4"), account: @lunchflow_account)

    assert_equal 15000, attributes[:market_value_minor]
    assert_equal 12000, attributes[:cost_basis_minor]
    assert_equal "JPY", attributes[:currency]
  end

  test "attributes_from_api maps the security fields" do
    attributes = Lunchflow::Holding.attributes_from_api(api_holding(currency: "USD", value: "1050.255", cost_basis: nil), account: @lunchflow_account)

    assert_equal "SMPL", attributes[:symbol]
    assert_equal "Sample Fund", attributes[:name]
    assert_equal "000000000", attributes[:cusip]
    assert_equal "BBG000000000", attributes[:figi]
    assert_nil attributes[:isin]
    assert_equal BigDecimal("2.5"), attributes[:shares]
    assert_equal 105026, attributes[:market_value_minor]
    assert_nil attributes[:cost_basis_minor]
    assert_equal({ "id" => "provider-1" }, attributes[:raw])
  end

  test "attributes_from_api falls back to the security currency" do
    api_record = api_holding(currency: "", value: "1.23456789")
    api_record["security"]["currency"] = "BTC"
    attributes = Lunchflow::Holding.attributes_from_api(api_record, account: @lunchflow_account)

    assert_equal 123456789, attributes[:market_value_minor]
    assert_equal "BTC", attributes[:currency]
  end

  test "attributes_from_api uses the account's currency only when the holding has no code" do
    attributes = Lunchflow::Holding.attributes_from_api(api_holding(currency: "", value: "10.5"), account: Lunchflow::Account.new(currency: "JPY"))

    assert_equal 11, attributes[:market_value_minor]
    assert_equal "JPY", attributes[:currency]
  end

  test "attributes_from_api returns nil for a currency code it can't resolve" do
    assert_nil Lunchflow::Holding.attributes_from_api(api_holding(currency: "XYZ", value: "10.5"), account: Lunchflow::Account.new(currency: "JPY"))
  end

  test "attributes_from_api returns nil when the holding has no code and the account's currency is unknown" do
    assert_nil Lunchflow::Holding.attributes_from_api(api_holding(currency: "", value: "10.5"), account: Lunchflow::Account.new(currency: "XYZ"))
  end

  private

    def api_holding(currency:, value:, cost_basis: nil)
      {
        "security" => { "name" => "Sample Fund", "currency" => currency, "tickerSymbol" => "SMPL", "figi" => "BBG000000000", "cusp" => "000000000", "isin" => nil },
        "quantity" => BigDecimal("2.5"),
        "price" => BigDecimal("1"),
        "value" => BigDecimal(value),
        "costBasis" => cost_basis && BigDecimal(cost_basis),
        "currency" => currency,
        "raw" => { "id" => "provider-1" }
      }
    end
end
