require "test_helper"

class Transaction::AttributeFilterTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @purchase = transactions(:one)
    @deposit = transactions(:two)
  end

  test "each displayed type filters by the same account pair in the same direction" do
    refund = @purchase.dup
    refund.update!(src_account: accounts(:expense_account), dest_account: accounts(:asset_account))
    clawback = @purchase.dup
    clawback.update!(dest_account: accounts(:revenue_account))
    transfer = @purchase.dup
    transfer.update!(dest_account: accounts(:linked_asset))

    { "withdrawal" => @purchase, "deposit" => @deposit, "refund" => refund,
      "clawback" => clawback, "transfer" => transfer }.each do |type, transaction|
      assert_equal type, Transaction::AttributeFilter.type_for(transaction)
      assert_equal [ transaction ], matches(transaction_type: type)
    end
  end

  test "an invalid edit with two counterpart accounts keeps the existing transfer fallback" do
    @purchase.src_account = accounts(:revenue_account)
    assert_equal "transfer", Transaction::AttributeFilter.type_for(@purchase)
  end

  test "cleared status composes with type and sources" do
    @purchase.update!(cleared: false)
    assert_equal [ @purchase ], matches(cleared_status: "uncleared", transaction_type: "withdrawal", sources: [ "manual" ])
    assert_equal [ @deposit ], matches(cleared_status: "cleared")
    assert_empty matches(cleared_status: "cleared", transaction_type: "withdrawal")
  end

  test "a source union includes each row once and manual means no attachments" do
    @purchase.transaction_sources.create!(sourceable: simplefin_transactions(:transaction_one))
    @purchase.transaction_sources.create!(sourceable: lunchflow_transactions(:transaction_one))
    assert_equal [ @purchase ], matches(sources: %w[simplefin lunchflow])
    assert_equal [ @purchase ], matches(sources: %w[lunchflow csv])
    assert_equal [ @deposit ], matches(sources: %w[manual])
    assert_equal [ @purchase, @deposit ], matches(sources: %w[manual simplefin])
    assert_equal [ @deposit ], matches(sources: %w[manual blockchain])
  end

  test "a transfer inherits both origins for filtering and is never counted as manual" do
    import = @user.csv_imports.create!(account: accounts(:asset_account),
      file: { io: StringIO.new("Description\nPayment\n"), filename: "sample.csv" })
    row = import.transactions.create!(row_index: 1, transacted_at: Time.current, amount_minor: 100, description: "Payment")
    @purchase.transaction_sources.create!(sourceable: row)
    @deposit.transaction_sources.create!(sourceable: blockchain_transactions(:sent))
    @deposit.update!(dest_account: accounts(:linked_asset), amount_minor: @purchase.amount_minor)
    merge = Transaction::Merge.new(@purchase, @deposit, user: @user, description: "Movement")
    assert merge.call, merge.errors.inspect

    assert_empty matches(sources: %w[manual])
    assert_equal [ merge.merged_transaction ], matches(sources: %w[csv])
    assert_equal [ merge.merged_transaction ], matches(sources: %w[blockchain])
    assert_equal [ merge.merged_transaction ], matches(sources: %w[csv blockchain], transaction_type: "transfer")
  end

  test "changing an account kind keeps both counterpart pairs in the Transfer results" do
    accounts(:asset_account).update!(kind: :expense)
    assert_equal "transfer", Transaction::AttributeFilter.type_for(@purchase.reload)
    assert_equal [ @purchase, @deposit ], matches(transaction_type: "transfer")
  end

  test "invalid criteria stay removable without broadening the search" do
    filter = Transaction::AttributeFilter.new(transaction_type: [ "refund" ], cleared_status: "unknown",
      sources: [ "csv", "invalid", "csv", "manual" ])
    assert_equal({ transaction_type: "invalid", cleared_status: "invalid", sources: %w[manual csv invalid] }, filter.params)
    assert_predicate filter.error, :present?
    assert_empty filter.apply(@user.transactions, user: @user)
  end

  private
    def matches(**params)
      Transaction::AttributeFilter.new(params).apply(@user.transactions.unmerged, user: @user).order(Transaction::Page::ORDER)
    end
end
