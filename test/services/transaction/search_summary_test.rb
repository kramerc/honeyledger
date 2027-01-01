require "test_helper"

class Transaction::SearchSummaryTest < ActiveSupport::TestCase
  test "counts each ledger row once across source matches, including equal amounts" do
    TransactionSource.create!(ledger_transaction: transactions(:one), sourceable: simplefin_transactions(:transaction_one))
    TransactionSource.create!(ledger_transaction: transactions(:one), sourceable: simplefin_transactions(:transaction_two))
    transactions(:two).update_column(:amount_minor, 5000)
    scope = users(:one).transactions.left_joins(:transaction_sources).order(Transaction::Page::ORDER)

    assert_equal [ Transaction::SearchSummary::Total.new(currencies(:usd), 2, 10000) ],
      Transaction::SearchSummary.call(scope)
  end

  test "gross amounts use each ledger currency's exact minor units and ignore the FX leg" do
    transactions(:one).update_columns(currency_id: currencies(:jpy).id, amount_minor: -123,
      fx_currency_id: currencies(:eth).id, fx_amount_minor: 17)
    transactions(:two).update_columns(currency_id: currencies(:eth).id, amount_minor: 10**20 + 1)

    assert_equal [
      Transaction::SearchSummary::Total.new(currencies(:eth), 1, 10**20 + 1),
      Transaction::SearchSummary::Total.new(currencies(:jpy), 1, 123)
    ], Transaction::SearchSummary.call(Transaction::Search.call(users(:one), "Asset Account"))
  end
end
