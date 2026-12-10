require "test_helper"

class LunchflowClientTest < ActiveSupport::TestCase
  test "accounts fetches with api key header" do
    client = LunchflowClient.new(api_key: "test_key")

    called_with = nil
    response = { "accounts" => [], "total" => 0 }
    stub_get = ->(*args) { called_with = args; response }

    # Stub code to return 200
    response.define_singleton_method(:code) { 200 }

    LunchflowClient.stub :get, stub_get do
      result = client.accounts
      assert_equal [], result
      assert_equal "/accounts", called_with[0]
      assert_equal "test_key", called_with[1][:headers]["x-api-key"]
    end
  end

  test "transactions fetches for specific account" do
    client = LunchflowClient.new(api_key: "test_key")

    called_with = nil
    response = { "transactions" => [ { "id" => "txn_1" } ], "total" => 1 }
    stub_get = ->(*args) { called_with = args; response }

    response.define_singleton_method(:code) { 200 }

    LunchflowClient.stub :get, stub_get do
      result = client.transactions(42, include_pending: true)
      assert_equal [ { "id" => "txn_1" } ], result
      assert_equal "/accounts/42/transactions", called_with[0]
      assert_equal true, called_with[1][:query][:include_pending]
    end
  end

  test "transactions defaults include_pending to false" do
    client = LunchflowClient.new(api_key: "test_key")

    called_with = nil
    response = { "transactions" => [] }
    stub_get = ->(*args) { called_with = args; response }

    response.define_singleton_method(:code) { 200 }

    LunchflowClient.stub :get, stub_get do
      client.transactions(42)
      # The Lunch Flow API value-checks the flag, so include_pending=false
      # correctly excludes pending transactions (verified against the live API).
      assert_equal false, called_with[1][:query][:include_pending]
    end
  end

  test "balance fetches for specific account" do
    client = LunchflowClient.new(api_key: "test_key")

    called_with = nil
    response = { "balance" => { "amount" => 1234.56, "currency" => "USD" } }
    stub_get = ->(*args) { called_with = args; response }

    response.define_singleton_method(:code) { 200 }

    LunchflowClient.stub :get, stub_get do
      result = client.balance(42)
      assert_equal({ "amount" => 1234.56, "currency" => "USD" }, result)
      assert_equal "/accounts/42/balance", called_with[0]
    end
  end

  test "holdings fetches for specific account and parses amounts as exact decimals" do
    client = LunchflowClient.new(api_key: "test_key")

    body = <<~JSON
      {
        "holdings": [
          {
            "security": { "name": "Sample Fund", "currency": "USD", "tickerSymbol": "SMPL", "figi": null, "cusp": null, "isin": null },
            "quantity": 12345.678901234567,
            "price": 1.5,
            "value": 18518.5183518518505,
            "costBasis": null,
            "currency": "USD",
            "raw": {}
          }
        ],
        "totalValue": 18518.5183518518505,
        "currency": "USD"
      }
    JSON
    called_with = nil
    response = holdings_response(200, body)

    LunchflowClient.stub :get, ->(*args) { called_with = args; response } do
      result = client.holdings(42)

      assert_equal "/accounts/42/holdings", called_with[0]
      assert_equal "test_key", called_with[1][:headers]["x-api-key"]
      holding = result[:holdings].first
      assert_instance_of BigDecimal, holding["quantity"]
      assert_equal BigDecimal("12345.678901234567"), holding["quantity"]
      assert_not_equal BigDecimal("12345.678901234567"), 12345.678901234567.to_d
      assert_equal BigDecimal("18518.5183518518505"), result[:total_value]
      assert_equal "USD", result[:currency]
      assert_equal "SMPL", holding["security"]["tickerSymbol"]
    end
  end

  test "holdings returns no holdings on 501" do
    client = LunchflowClient.new(api_key: "test_key")
    response = holdings_response(501, '{"error":"Not Implemented","message":"Holdings not supported for this account type"}')

    LunchflowClient.stub :get, response do
      assert_equal({ holdings: [], total_value: nil, currency: nil }, client.holdings(42))
    end
  end

  test "holdings raises Error on other error status codes" do
    client = LunchflowClient.new(api_key: "test_key")
    response = holdings_response(500, '{"message":"Something went wrong"}')

    LunchflowClient.stub :get, response do
      error = assert_raises(LunchflowClient::Error) { client.holdings(42) }
      assert_equal "Something went wrong", error.message
    end
  end

  test "holdings raises Error on a malformed successful response" do
    client = LunchflowClient.new(api_key: "test_key")
    response = holdings_response(200, '{"holdings": [')

    LunchflowClient.stub :get, response do
      error = assert_raises(LunchflowClient::Error) { client.holdings(42) }
      assert_match "Invalid holdings response", error.message
    end
  end

  test "raises UnauthorizedError on 401" do
    client = LunchflowClient.new(api_key: "bad_key")

    response = { "error" => "Unauthorized", "message" => "Invalid API key" }
    response.define_singleton_method(:code) { 401 }

    LunchflowClient.stub :get, response do
      error = assert_raises(LunchflowClient::UnauthorizedError) { client.accounts }
      assert_equal "Invalid API key", error.message
    end
  end

  test "raises UnauthorizedError on 403" do
    client = LunchflowClient.new(api_key: "expired_key")

    response = { "error" => "Forbidden", "message" => "Active subscription required. Please subscribe to use the API." }
    response.define_singleton_method(:code) { 403 }

    LunchflowClient.stub :get, response do
      error = assert_raises(LunchflowClient::UnauthorizedError) { client.accounts }
      assert_equal "Active subscription required. Please subscribe to use the API.", error.message
    end
  end

  test "raises Error on other error status codes" do
    client = LunchflowClient.new(api_key: "test_key")

    response = { "error" => "Internal Server Error", "message" => "Something went wrong" }
    response.define_singleton_method(:code) { 500 }

    LunchflowClient.stub :get, response do
      error = assert_raises(LunchflowClient::Error) { client.accounts }
      assert_equal "Something went wrong", error.message
    end
  end

  private

    # A stand-in for an HTTParty response: the raw body text, the status code,
    # and [] over the default (Float) parse, which handle_errors! reads.
    def holdings_response(code, body)
      response = begin
        JSON.parse(body)
      rescue JSON::ParserError
        {}
      end
      response.define_singleton_method(:code) { code }
      response.define_singleton_method(:body) { body }
      response
    end
end
