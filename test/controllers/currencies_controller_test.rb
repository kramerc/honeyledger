require "test_helper"

class CurrenciesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @currency = currencies(:usd)
    sign_in_as(users(:one))
  end

  test "requires authentication" do
    sign_out

    get currencies_url
    assert_redirected_to new_session_url
  end

  test "should get index" do
    get currencies_url
    assert_response :success
  end

  test "should get index as JSON without loading the sidebar accounts" do
    assert_no_queries_match(/FROM "accounts"/) do
      get currencies_url(format: :json)
    end

    assert_response :success
    assert_equal "application/json", response.media_type
  end

  test "should get new" do
    get new_currency_url
    assert_response :success
  end

  test "should create currency" do
    assert_difference("Currency.count") do
      post currencies_url, params: { currency: { name: "British Pound", kind: "fiat", symbol: "£", code: "GBP", decimal_places: 2, active: true } }
    end

    assert_redirected_to currency_url(Currency.last)
  end

  test "should show currency" do
    get currency_url(@currency)
    assert_response :success
  end

  test "should get edit" do
    get edit_currency_url(@currency)
    assert_response :success
  end

  test "should update currency" do
    patch currency_url(@currency), params: { currency: { name: @currency.name, kind: @currency.kind, symbol: @currency.symbol, code: @currency.code, decimal_places: @currency.decimal_places, active: @currency.active } }
    assert_redirected_to currency_url(@currency)
  end

  test "should not create currency with invalid params" do
    assert_no_difference("Currency.count") do
      post currencies_url, params: { currency: { name: "", kind: "fiat", symbol: "", code: "", decimal_places: nil, active: true } }
    end

    assert_response :unprocessable_entity
  end

  test "should not update currency with invalid params" do
    original_code = @currency.code

    patch currency_url(@currency), params: { currency: { code: "" } }

    assert_response :unprocessable_entity
    assert_equal original_code, @currency.reload.code
  end

  test "should destroy currency" do
    # Create a currency that's not used by any accounts or transactions
    unused_currency = Currency.create!(
      name: "Test Currency",
      kind: "fiat",
      symbol: "TC",
      code: "TST",
      decimal_places: 2,
      active: false
    )

    assert_difference("Currency.count", -1) do
      delete currency_url(unused_currency)
    end

    assert_redirected_to currencies_url
  end
end
