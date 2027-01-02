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

  test "matches both Lunch Flow fields and SimpleFIN once without replacing the ledger description" do
    simplefin = simplefin_transactions(:transaction_one)
    simplefin.update!(description: "Original 50%_off", extra: { note: "Hidden metadata" })
    lunchflow = lunchflow_transactions(:transaction_one)
    lunchflow.update!(description: "Original payment", merchant: "Original vendor")
    @purchase.transaction_sources.create!(sourceable: simplefin)
    @purchase.transaction_sources.create!(sourceable: lunchflow)

    assert_equal [ @purchase ], search("  ORIGINAL  ")
    assert_equal [ @purchase ], search("50%_off")
    assert_empty search("Hidden metadata")
    assert_equal [ "Grocery Store" ], search("vendor").pluck(:description)
    assert_equal [ @purchase ], search("payment")

    simplefin.update!(description: nil)
    lunchflow.update!(merchant: nil)
    assert_equal [ @purchase ], search("payment")
    assert_empty search("vendor")
    lunchflow.update!(description: nil, merchant: "Sample vendor")
    assert_equal [ @purchase ], search("vendor")
    assert_empty search("payment")
  end

  test "matches only the mapped CSV description" do
    row = create_csv_transaction(description: "Imported text", raw: { note: "Private column" })
    @purchase.transaction_sources.create!(sourceable: row)
    assert_equal [ @purchase ], search("imported text")
    assert_empty search("Private column")
  end

  test "matches a wallet counterparty and skips fee rows without one" do
    sent = blockchain_transactions(:sent)
    @purchase.transaction_sources.create!(sourceable: sent)
    @deposit.transaction_sources.create!(sourceable: blockchain_transactions(:sent_fee))
    assert_equal [ @purchase ], search(sent.counterparty.upcase)
    assert_empty search(sent.txid)
  end

  test "source matches require ownership of both the source and ledger row" do
    # Even a misplaced attachment must not expose another user's source text.
    other_row = transactions(:opening_balance_revenue)
    {
      simplefin_transactions(:transaction_one) => :description,
      lunchflow_transactions(:transaction_one) => :description,
      lunchflow_transactions(:transaction_two) => :merchant,
      create_csv_transaction(description: "Imported text") => :description,
      blockchain_transactions(:sent) => :counterparty
    }.each do |source, field|
      text = source.public_send(field)
      attachment = other_row.transaction_sources.create!(sourceable: source)
      assert_empty search(text), "#{source.class} #{field} exposed another user's ledger row"
      assert_empty Transaction::Search.call(users(:two), text), "#{source.class} #{field} exposed another user's source"

      attachment.update!(ledger_transaction: @purchase)
      assert_equal [ @purchase ], search(text), "#{source.class} #{field} did not match its owner's row"
    end
  end

  test "sources on both merged origins find one transfer on the next page" do
    @deposit.update!(dest_account: accounts(:linked_asset), amount_minor: @purchase.amount_minor)
    @purchase.transaction_sources.create!(sourceable: simplefin_transactions(:transaction_one))
    @deposit.transaction_sources.create!(sourceable: simplefin_transactions(:transaction_two))
    merge = Transaction::Merge.new(@purchase, @deposit, user: @user, description: "Internal movement")
    assert merge.call, merge.errors.inspect
    recent = @user.transactions.create!(src_account: accounts(:one), dest_account: accounts(:expense_account),
      description: "Test Transaction", amount_minor: 100, currency: currencies(:usd), transacted_at: Time.current)

    scope = search("test transaction").unmerged.unexcluded
    first = Transaction::Page.new(scope, size: 1)
    assert_equal [ recent ], first.transactions
    second = Transaction::Page.new(scope, size: 1, cursor: first.next_cursor)
    assert_equal [ merge.merged_transaction ], second.transactions
    assert_nil second.next_cursor
    assert_equal [ merge.merged_transaction ], search("transaction 2").unmerged
  end

  private
    def create_csv_transaction(description:, raw: {})
      import = @user.csv_imports.create!(account: accounts(:asset_account),
        file: { io: StringIO.new("Description\n#{description}\n"), filename: "sample.csv" })
      import.transactions.create!(row_index: 1, transacted_at: Time.current,
        amount_minor: 100, description: description, raw: raw)
    end

    def search(query)
      Transaction::Search.call(@user, query).order(Transaction::Page::ORDER)
    end
end
