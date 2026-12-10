# One position in a Lunch Flow account's holdings snapshot. Lunch Flow's
# normalized holding carries no stable id, so Lunchflow::RefreshJob replaces
# an account's whole set on each refresh rather than upserting by key.
class Lunchflow::Holding < ApplicationRecord
  include AggregatorHolding

  # Matches the currencies.decimal_places column default, for a holding whose
  # currency and account currency are both unknown to the ledger.
  DEFAULT_DECIMAL_PLACES = 2

  belongs_to :account

  # Builds attributes from one entry of LunchflowClient#holdings. Amounts are
  # BigDecimals from the client; value and costBasis scale to minor units with
  # the holding currency's decimal places, falling back to the account's.
  def self.attributes_from_api(api_holding, account:)
    security = api_holding["security"] || {}
    currency_code = api_holding["currency"].presence || security["currency"].to_s
    currency = Currency.find_by(code: currency_code) || account.ledger_currency
    decimal_places = currency&.decimal_places || DEFAULT_DECIMAL_PLACES

    {
      symbol: security["tickerSymbol"],
      name: security["name"].to_s,
      currency: currency_code,
      cusip: security["cusp"],
      figi: security["figi"],
      isin: security["isin"],
      shares: api_holding["quantity"],
      price: api_holding["price"],
      market_value_minor: Minorable::Helpers.minor_from(api_holding["value"], decimal_places),
      cost_basis_minor: Minorable::Helpers.minor_from(api_holding["costBasis"], decimal_places),
      raw: api_holding["raw"] || {}
    }
  end
end
