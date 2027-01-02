require "test_helper"

class Transaction::ReferenceFilterTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @bank = accounts(:asset_account)
    @other = accounts(:linked_asset)
    @purchase = transactions(:one)
    @deposit = transactions(:two)
  end

  test "either side finds both transfers once and directional fields require the selected direction" do
    outbound = @purchase.dup
    outbound.update!(dest_account: @other)
    inbound = @deposit.dup
    inbound.update!(src_account: @other)
    assert_equal [ outbound, inbound ].sort_by(&:id), matches(account_ids: [ @other.id ])
    assert_equal [ outbound ], matches(account_ids: [ @bank.id, @other.id ], from_account_ids: [ @bank.id ], to_account_ids: [ @other.id ])
    assert_equal [ inbound ], matches(from_account_ids: [ @other.id ], to_account_ids: [ @bank.id ])
    assert_empty matches(from_account_ids: [ @bank.id ], to_account_ids: [ @bank.id ])
    assert_equal [ @deposit, inbound ].sort_by(&:id), matches(from_account_ids: [ @other.id, @deposit.src_account_id ], to_account_ids: [ @bank.id ])
  end

  test "uncategorized is explicit and can be combined with selected categories" do
    @deposit.update!(category: nil)
    other = @purchase.dup
    other.update!(category: @user.categories.create!(name: "Travel"))
    assert_equal [ @deposit ], matches(category_ids: [ "uncategorized" ])
    assert_equal [ @purchase, @deposit ].sort_by(&:id), matches(category_ids: [ @purchase.category_id, "uncategorized" ])
    assert_equal [ @purchase, other ].sort_by(&:id), matches(category_ids: [ @purchase.category_id, other.category_id ])
    assert_equal [ @purchase ], matches(category_ids: [ @purchase.category_id ], account_ids: [ @bank.id ])
  end

  test "foreign and invalid IDs fail closed even alongside valid choices" do
    @purchase.update!(category: nil)
    assert_empty matches(category_ids: [ categories(:two).id, "uncategorized" ])
    assert_empty matches(category_ids: [ "missing" ])
    assert_empty matches(account_ids: [ @bank.id, accounts(:two).id ])
    assert_empty matches(from_account_ids: [ "#{@bank.id}extra" ])
  end

  private
    def matches(**params)
      Transaction::ReferenceFilter.new(@user, params).apply(@user.transactions).order(:id).to_a
    end
end
