require "test_helper"

class Transaction::SearchTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @purchase = transactions(:one)
    @deposit = transactions(:two)
  end

  test "matches literal substrings regardless of case and trims surrounding spaces" do
    @purchase.update!(description: "Sample 50%_off", category: nil)
    assert_equal [ @purchase ], search("  PLe 50  ")
    assert_equal [ @purchase ], search("%")
    assert_equal [ @purchase ], search("_")
    assert_empty search("50%Xoff")
  end

  test "matches either account and category once per ledger row" do
    assert_equal [ @purchase ], search("expense acc")
    assert_equal [ @deposit ], search("revenue acc")
    assert_equal [ @purchase, @deposit ], search("asset acc")
    @purchase.update!(description: categories(:one).name)
    assert_equal [ @purchase, @deposit ], search(categories(:one).name)
  end

  test "blank and matching queries remain within the user's ledger" do
    transactions(:opening_balance_revenue).update_column(:description, "Grocery Store")
    assert_equal [ @purchase ], search("Grocery Store")
    assert_equal @user.transactions.order(Transaction::Page::ORDER).to_a, search("  ")
  end

  test "filters before the page boundary and resumes below the last match" do
    @user.transactions.create!(src_account: accounts(:one), dest_account: accounts(:expense_account),
      description: "Unrelated", amount_minor: 100, currency: currencies(:usd), transacted_at: Time.current)
    scope = search("asset account")
    first = Transaction::Page.new(scope, size: 1)
    assert_equal [ @purchase ], first.transactions
    second = Transaction::Page.new(scope, size: 1, cursor: first.next_cursor)
    assert_equal [ @deposit ], second.transactions
    assert_nil second.next_cursor
  end

  private
    def search(query)
      Transaction::Search.call(@user, query).order(Transaction::Page::ORDER)
    end
end
