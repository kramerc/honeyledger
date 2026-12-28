require "test_helper"

class AccountsHelperTest < ActionView::TestCase
  include ERB::Util
  include ApplicationHelper
  include CurrenciesHelper

  # position_amount, position_shares

  test "position_amount formats in the position's currency and dashes what the feed left out" do
    assert_equal "$12.34", position_amount(1234, currencies(:usd))
    assert_equal "—", position_amount(nil, currencies(:usd))
    assert_equal "—", position_amount(1234, nil)
  end

  test "position_shares keeps the share count's own precision" do
    assert_equal "1,234", position_shares(BigDecimal("1234"))
    assert_equal "10.5", position_shares(BigDecimal("10.500"))
    assert_equal "0.00012345", position_shares(BigDecimal("0.00012345"))
  end


  # account_sidebar_link

  test "account_sidebar_link renders link to account transactions path" do
    account = accounts(:asset_account)
    result = account_sidebar_link(account)

    assert_match account_transactions_path(account), result
  end

  test "account_sidebar_link includes account name" do
    account = accounts(:asset_account)
    result = account_sidebar_link(account)

    assert_match account.name, result
  end

  test "account_sidebar_link gives the link a stable dom id for broadcast updates" do
    account = accounts(:asset_account)
    result = account_sidebar_link(account)

    assert_match(/id="#{ActionView::RecordIdentifier.dom_id(account, :sidebar_link)}"/, result)
  end

  test "account_sidebar_link shows positive balance class for zero balance" do
    account = accounts(:asset_account)
    account.balance_minor = 0
    result = account_sidebar_link(account)

    assert_match(/account__balance--positive/, result)
    assert_no_match(/account__balance--negative/, result)
  end

  test "account_sidebar_link shows positive balance class for positive balance" do
    account = accounts(:asset_account)
    account.balance_minor = 1500
    result = account_sidebar_link(account)

    assert_match(/account__balance--positive/, result)
    assert_no_match(/account__balance--negative/, result)
  end

  test "account_sidebar_link shows negative balance class for negative balance" do
    account = accounts(:asset_account)
    account.balance_minor = -500
    result = account_sidebar_link(account)

    assert_match(/account__balance--negative/, result)
    assert_no_match(/account__balance--positive/, result)
  end

  test "account_sidebar_link omits balance when balance_minor is nil" do
    account = accounts(:asset_account)
    account.balance_minor = nil
    result = account_sidebar_link(account)

    assert_no_match(/account__balance--positive/, result)
    assert_no_match(/account__balance--negative/, result)
  end

  test "account_sidebar_link has active class on exact transactions path" do
    account = accounts(:asset_account)
    result = account_sidebar_link(account, active_path: account_transactions_path(account))

    assert_match(/\bactive\b/, result)
  end

  test "account_sidebar_link has active class on sub-path of account" do
    account = accounts(:asset_account)
    result = account_sidebar_link(account, active_path: "#{account_path(account)}/something")

    assert_match(/\bactive\b/, result)
  end

  test "account_sidebar_link has no active class on a different account path" do
    account = accounts(:asset_account)
    other = accounts(:liability_account)
    result = account_sidebar_link(account, active_path: account_transactions_path(other))

    assert_no_match(/\bactive\b/, result)
  end

  test "account_sidebar_link has no active class on unrelated path" do
    account = accounts(:asset_account)
    result = account_sidebar_link(account, active_path: "/categories")

    assert_no_match(/\bactive\b/, result)
  end

  test "account_sidebar_link has no active class when active_path is nil (broadcast render)" do
    account = accounts(:asset_account)
    result = account_sidebar_link(account)

    assert_no_match(/\bactive\b/, result)
  end

  # account_options

  test "account_options returns collection" do
    accounts = [
      accounts(:one),
      accounts(:two)
    ]

    expected_options = [
      [ "Account One", accounts(:one).id, { data: {
        currency: accounts(:one).currency.code, kind: accounts(:one).kind
      } } ],
      [ "Account Two", accounts(:two).id, { data: {
        currency: accounts(:two).currency.code, kind: accounts(:two).kind
      } } ]
    ]
    assert_equal expected_options, account_options(accounts)
  end

  test "grouped_account_options_for_select returns grouped options with specified asset kinds" do
    accounts = [
      accounts(:one),
      accounts(:two)
    ]

    html = grouped_account_options_for_select(accounts, [ :asset ])

    expected_html = <<~HTML
      <optgroup label="Asset">
        <option data-currency="USD" data-kind="asset" value="#{accounts(:one).id}">Account One</option>
      </optgroup>
    HTML
    assert_dom_equal expected_html, html
  end

  # transaction_account_options_for_select

  test "transaction_account_options_for_select lists a party with both accounts once" do
    expense = accounts(:expense_account)
    revenue = Account.create!(user: users(:one), currency: currencies(:usd), name: expense.name, kind: :revenue)
    listed = [ accounts(:asset_account), revenue, expense, accounts(:revenue_account) ]

    groups = Nokogiri::HTML5.fragment(transaction_account_options_for_select(listed)).css("optgroup")
    assert_equal [ "Asset", "Expense & revenue" ], groups.map { |group| group["label"] }
    assert_equal [ [ expense.name, expense.id.to_s, "true" ], [ "Revenue Account", accounts(:revenue_account).id.to_s, "false" ] ],
      groups.last.css("option").map { |option| [ option.text, option["value"], option["data-expense"] ] }

    # The option stands for whichever of the two the transaction uses.
    selected = Nokogiri::HTML5.fragment(transaction_account_options_for_select(listed, selected: revenue)).at_css("option[selected]")
    assert_equal [ revenue.id.to_s, "revenue" ], [ selected["value"], selected["data-kind"] ]
  end

  test "transaction_account_options_for_select selects the party of an account not saved yet" do
    unsaved = accounts(:revenue_account).counterpart_of_kind(:expense)

    selected = Nokogiri::HTML5.fragment(transaction_account_options_for_select([ accounts(:revenue_account) ], selected: unsaved)).at_css("option[selected]")
    assert_equal accounts(:revenue_account).id.to_s, selected["value"]
  end

  test "transaction_account_options_for_select tells same-named parties apart by currency" do
    euro = Account.create!(user: users(:one), currency: currencies(:eur), name: "Expense Account", kind: :revenue)

    options = Nokogiri::HTML5.fragment(transaction_account_options_for_select([ accounts(:expense_account), euro ])).css("option")
    assert_equal [ "Expense Account (USD)", "Expense Account (EUR)" ], options.map(&:text)
  end
end
