class LunchflowClient
  include HTTParty
  base_uri "https://lunchflow.app/api/v1"

  def initialize(api_key:)
    @api_key = api_key
  end

  def accounts
    response = self.class.get("/accounts", headers: auth_headers)
    handle_errors!(response)
    response["accounts"]
  end

  def transactions(account_id, include_pending: false)
    response = self.class.get("/accounts/#{account_id}/transactions", headers: auth_headers, query: {
      include_pending: include_pending
    }.compact)
    handle_errors!(response)
    response["transactions"]
  end

  def balance(account_id)
    response = self.class.get("/accounts/#{account_id}/balance", headers: auth_headers)
    handle_errors!(response)
    response["balance"]
  end

  # Returns { holdings:, total_value:, currency: }. The body is parsed with
  # BigDecimal so the JSON floats Lunch Flow sends never pass through Float.
  # A 501 ("Holdings not supported for this account type") means the account
  # has no holdings, not an error.
  def holdings(account_id)
    response = self.class.get("/accounts/#{account_id}/holdings", headers: auth_headers)
    return { holdings: [], total_value: nil, currency: nil } if response.code == 501

    handle_errors!(response)
    data = JSON.parse(response.body, decimal_class: BigDecimal)
    { holdings: data["holdings"] || [], total_value: data["totalValue"], currency: data["currency"] }
  rescue JSON::ParserError => e
    raise Error, "Invalid holdings response: #{e.message}"
  end

  private

  def auth_headers
    { "x-api-key" => @api_key }
  end

  def handle_errors!(response)
    case response.code
    when 401, 403
      raise UnauthorizedError, response["message"] || "Unauthorized"
    when 200..299
      # OK
    else
      raise Error, response["message"] || "API error (#{response.code})"
    end
  end

  class Error < StandardError; end
  class UnauthorizedError < Error; end
end
