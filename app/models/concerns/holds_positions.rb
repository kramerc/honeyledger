# An aggregator account that mirrors brokerage positions (Simplefin::Account,
# Lunchflow::Account). Include after AggregatorLinkable, whose empty defaults
# this overrides. Holdings are display-only: nothing here posts to the ledger.
module HoldsPositions
  extend ActiveSupport::Concern

  # The holding columns the account summary header is rendered from.
  DISPLAYED_HOLDING_COLUMNS = %i[ symbol name currency shares market_value_minor cost_basis_minor ].freeze

  # The reported balance split into cash and investments, in the minor units
  # of the currency the aggregator reported the balance in.
  CashSplit = Data.define(:cash_minor, :investments_minor, :currency)

  included do
    has_many :holdings, dependent: :destroy
  end

  # Holdings in display order: largest position first within each currency.
  def positions
    holdings.sort_by { |holding| [ holding.currency, -holding.market_value_minor, holding.name ] }
  end

  # Whatever the feed lists as a holding is an investment, a core money-market
  # fund included, and the rest of the balance is cash (negative on margin).
  # Nil when there is nothing to split, or when the amounts can't be added up:
  # an unknown currency, or a holding priced in another one.
  def cash_split
    return if balance.blank? || holdings.empty?

    reported_currency = Currency.find_by(code: currency.to_s.upcase)
    return if reported_currency.nil?
    return unless holdings.all? { |holding| holding.ledger_currency == reported_currency }

    investments_minor = holdings_total_minor(reported_currency)
    balance_minor = Minorable::Helpers.minor_from(balance, reported_currency.decimal_places)
    CashSplit.new(cash_minor: balance_minor - investments_minor, investments_minor: investments_minor, currency: reported_currency)
  end

  # Runs the block, which writes a new holdings snapshot, in one DB transaction
  # under a row lock, so overlapping refreshes of one account can't interleave.
  # Then refreshes the linked ledger accounts' summary headers, but only if
  # something they show changed.
  def update_holdings_snapshot
    changed = self.class.transaction do
      lock!
      previous = displayed_holdings
      yield
      displayed_holdings != previous
    end

    broadcast_ledger_summaries if changed
  end

  private

    def holdings_total_minor(_reported_currency)
      holdings.sum(&:market_value_minor)
    end

    # Read from the database, not the association's loaded records. Sorted,
    # because Lunch Flow's holdings are recreated with new ids every time.
    def displayed_holdings
      holdings.scope.pluck(*DISPLAYED_HOLDING_COLUMNS).sort_by(&:to_s)
    end
end
