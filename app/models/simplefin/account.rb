class Simplefin::Account < ApplicationRecord
  include Minorable
  include AggregatorLinkable

  minorable :balance, with: :ledger_currency

  has_many :transactions, dependent: :destroy
  has_many :holdings, dependent: :destroy

  # Institution name, surfaced from the SimpleFIN `org` JSON so callers can treat
  # SimpleFIN and Lunch Flow accounts uniformly (Lunch Flow has this as a column).
  def institution_name
    org&.[]("name")
  end

  def current?(threshold = connection&.refreshed_at)
    return false if last_seen_at.nil?
    return false if threshold.nil?

    last_seen_at >= threshold
  end

  # Maps the SimpleFIN account's currency to a ledger currency.
  # This is not an association because SimpleFIN might provide a currency that is not registered in the app.
  def ledger_currency
    @ledger_currency ||= ledger_account&.currency || Currency.find_by(code: currency)
  end

  # Returns suggested opening balance attributes that align with the present SimpleFIN data.
  # Returns a hash with :amount (BigDecimal) and :transacted_at, or nil if no currency is available.
  def suggested_opening_balance
    return nil if ledger_currency.nil?

    # Find the oldest date and calculate the opening balance from SimpleFIN transactions
    amount = balance.to_d
    oldest_date = balance_date || Time.current

    transactions.each do |simplefin_transaction|
      date = [
        simplefin_transaction.transacted_at,
        simplefin_transaction.posted,
        simplefin_transaction.created_at
      ].compact.min

      oldest_date = date if date < oldest_date
      # Signed by the direction the importer will post the row in, not by the feed's
      # sign — the two disagree for an inbound transfer the feed signed negative (#227).
      amount -= simplefin_transaction.signed_ledger_amount
    end

    {
      amount: amount,
      transacted_at: oldest_date.beginning_of_day
    }
  end
end
