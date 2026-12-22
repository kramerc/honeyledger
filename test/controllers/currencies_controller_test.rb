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

  test "should show currency" do
    get currency_url(@currency)
    assert_response :success
  end

  test "should show currency as JSON" do
    get currency_url(@currency, format: :json)

    assert_response :success
    assert_equal @currency.code, response.parsed_body["code"]
  end

  test "has no new or edit page" do
    get "/currencies/new"
    assert_response :not_found

    get "/currencies/#{@currency.id}/edit"
    assert_response :not_found
  end

  test "does not create a currency" do
    [ "/currencies", "/currencies.json" ].each do |path|
      assert_no_difference("Currency.count") do
        post path, params: { currency: { name: "Test Currency", kind: "fiat", symbol: "TC", code: "TST", decimal_places: 2, active: true } }
      end

      assert_response :not_found
    end
  end

  test "does not update a currency" do
    [ "/currencies/#{@currency.id}", "/currencies/#{@currency.id}.json" ].each do |path|
      %i[ patch put ].each do |verb|
        assert_no_changes -> { @currency.reload.attributes } do
          public_send(verb, path, params: { currency: { name: "Renamed", decimal_places: 4 } })
        end

        assert_response :not_found
      end
    end
  end

  test "does not delete a currency" do
    # Unused, so no association would block the deletion.
    unused_currency = Currency.create!(name: "Test Currency", kind: "fiat", symbol: "TC", code: "TST", decimal_places: 2)

    [ "/currencies/#{unused_currency.id}", "/currencies/#{unused_currency.id}.json" ].each do |path|
      assert_no_difference("Currency.count") { delete path }
      assert_response :not_found
    end
  end
end
