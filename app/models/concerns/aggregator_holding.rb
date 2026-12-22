# Shared reader interface for aggregator holdings mirrors
# (Simplefin::Holding, Lunchflow::Holding): symbol, name, currency, ledger_currency,
# shares, market_value_minor, cost_basis_minor, unrealized_gain_minor.
module AggregatorHolding
  extend ActiveSupport::Concern

  included do
    attribute :market_value_minor, MinorUnitsType.new
    attribute :cost_basis_minor, MinorUnitsType.new
  end

  def unrealized_gain_minor
    return if market_value_minor.nil? || cost_basis_minor.nil?

    market_value_minor - cost_basis_minor
  end

  # The holding's own currency, or the account's when the holding has none:
  # SimpleFIN leaves `currency` blank on a holding priced in the account
  # currency. An explicit code the app doesn't know resolves to nil rather
  # than borrowing the account's scale.
  def ledger_currency
    currency.present? ? Currency.find_by(code: currency) : account&.ledger_currency
  end
end
