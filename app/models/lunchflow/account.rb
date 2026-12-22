class Lunchflow::Account < ApplicationRecord
  include Minorable
  include AggregatorLinkable
  include HoldsPositions

  minorable :balance, with: :ledger_currency

  has_many :transactions, dependent: :destroy

  validates :remote_id, uniqueness: { scope: :connection_id }

  def current?(threshold = connection&.refreshed_at)
    return false if last_seen_at.nil?
    return false if threshold.nil?

    last_seen_at >= threshold
  end

  # Maps the Lunch Flow account's currency to a ledger currency.
  def ledger_currency
    @ledger_currency ||= ledger_account&.currency || Currency.find_by(code: currency)
  end

  # Returns suggested opening balance attributes that align with the present Lunch Flow data.
  # Returns a hash with :amount (BigDecimal) and :transacted_at, or nil if no currency is available.
  def suggested_opening_balance
    return nil if ledger_currency.nil?

    amount = balance.to_d
    oldest_date = Date.current

    transactions.each do |lunchflow_transaction|
      date = lunchflow_transaction.date || lunchflow_transaction.created_at.to_date
      oldest_date = date if date < oldest_date
      # Signed by the direction the importer will post the row in, not by the feed's
      # sign — the two disagree for an inbound transfer the feed signed negative (#227).
      amount -= lunchflow_transaction.signed_ledger_amount
    end

    {
      amount: amount,
      transacted_at: oldest_date.beginning_of_day
    }
  end

  private

    # Lunch Flow reports the holdings' total itself; prefer it to our own sum.
    def holdings_total_minor(reported_currency)
      Minorable::Helpers.minor_from(holdings_total_value, reported_currency.decimal_places) || super
    end

    # The reported total feeds the cash split, so a change to it alone counts.
    def displayed_holdings
      [ holdings_total_value, super ]
    end
end
