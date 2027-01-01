class Transaction::SearchSummary
  Total = Data.define(:currency, :count, :amount_minor)

  def self.call(scope)
    # A source join can match several times. Aggregate ledger rows by identity,
    # so equal amounts on different transactions still contribute separately.
    groups = Transaction.where(id: scope.reorder(nil).reselect(:id))
      .group(:currency_id)
      .pluck(:currency_id, Arel.sql("COUNT(*)"), Arel.sql("SUM(ABS(transactions.amount_minor))"))

    currencies = Currency.where(id: groups.map(&:first)).index_by(&:id)
    groups.map do |currency_id, count, amount_minor|
      Total.new(currencies.fetch(currency_id), count, amount_minor.to_i)
    end.sort_by { |total| total.currency.code }
  end
end
