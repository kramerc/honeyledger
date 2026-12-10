# Shared reader interface for aggregator holdings mirrors
# (Simplefin::Holding, Lunchflow::Holding): symbol, name, currency,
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
end
