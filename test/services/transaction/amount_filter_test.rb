require "test_helper"

class Transaction::AmountFilterTest < ActiveSupport::TestCase
  setup do
    @first = transactions(:one)
    @second = transactions(:two)
    @scope = users(:one).transactions.where(id: [ @first, @second ])
  end

  test "magnitudes use each ledger currency and ignore foreign amounts" do
    @first.update_columns(amount_minor: -5000, fx_currency_id: currencies(:eur).id, fx_amount_minor: 3000)
    @second.update_columns(currency_id: currencies(:jpy).id, amount_minor: 50)
    assert_equal @scope.ids.sort, matches(exact_amount: "50.00")
    assert_equal [ @first.id ], matches(currency: "USD")
    assert_equal [ @second.id ], matches(currency: "JPY", min_amount: "50", max_amount: "50")
    assert_empty matches(currency: "EUR")
    assert_empty matches(exact_amount: "30")
  end

  test "pasted ledger amounts accept known prefixes and strictly grouped thousands" do
    assert_equal [ @second.id ], matches(exact_amount: "$2,500.00")
    assert_equal [ @second.id ], matches(min_amount: "2,499.999", max_amount: "$2,500.00")
    @first.update_columns(currency_id: currencies(:eth).id, amount_minor: 10**18 + 1)
    assert_equal [ @first.id ], matches(exact_amount: "Ξ1.000000000000000001")
    %w[2,50 2,5,00 25,00.00 ?2500 $2.500,00].each do |value|
      assert_equal "Invalid amount", Transaction::AmountFilter.new(exact_amount: value).label
    end
  end

  test "bounds between minor units are never rounded" do
    @second.update_columns(currency_id: currencies(:jpy).id, amount_minor: 51)
    assert_empty matches(exact_amount: "50.001")
    assert_equal [ @second.id ], matches(min_amount: "50.001")
    assert_equal [ @first.id ], matches(max_amount: "50.999")
    assert_empty matches(min_amount: "50.001", max_amount: "50.999")
    @first.update_column(:amount_minor, 0)
    assert_equal [ @first.id ], matches(exact_amount: "0")
    assert_equal [ @first.id ], matches(max_amount: ".01")
  end

  test "one wei distinguishes large amounts even at inclusive endpoints" do
    amount = 10**48
    @first.update_columns(currency_id: currencies(:eth).id, amount_minor: amount)
    @second.update_columns(currency_id: currencies(:eth).id, amount_minor: amount + 1)
    exact = "#{10**30}.000000000000000001"
    assert_equal [ @second.id ], matches(exact_amount: exact)
    assert_equal [ @second.id ], matches(min_amount: exact, max_amount: exact)
    assert_equal [ @first.id ], matches(max_amount: (10**30).to_s)
  end

  test "invalid inputs give a removable error and no rows" do
    [ { exact_amount: "-1" }, { min_amount: "1e5" }, { max_amount: "NaN" }, { min_amount: "10", max_amount: "9" },
      { exact_amount: "0", max_amount: "5" } ].each do |params|
      filter = Transaction::AmountFilter.new(params)
      assert_equal "Invalid amount", filter.label
      assert_empty filter.apply(@scope)
    end
    assert_empty matches(currency: "missing")
  end

  test "labels preserve decimal input and omit blanks" do
    assert_equal "Amount 1.00", Transaction::AmountFilter.new("exact_amount" => "1.00").label
    assert_equal "Amount 1 to 2", Transaction::AmountFilter.new(min_amount: "1", max_amount: "2").label
    assert_equal "At least 1", Transaction::AmountFilter.new(min_amount: "1").label
    assert_equal "At most 2", Transaction::AmountFilter.new(max_amount: "2").label
    assert_nil Transaction::AmountFilter.new(min_amount: " ").label
  end

  private
    def matches(params)
      Transaction::AmountFilter.new(params).apply(@scope).ids.sort
    end
end
