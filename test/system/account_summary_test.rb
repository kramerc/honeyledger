require "application_system_test_case"

class AccountSummaryTest < ApplicationSystemTestCase
  setup do
    @user = users(:one)
    sign_in_as(@user)
  end

  test "an account's transactions page heads the list with its name, kind, and balance" do
    account = accounts(:liability_account)
    account.update!(balance_minor: -12_345)

    visit account_transactions_path(account)

    within("#" + dom_id(account, :summary)) do
      assert_selector "h1", text: account.name
      assert_text "Liability"
      assert_selector ".account-summary__amount--negative", text: "-$123.45"
      assert_text "USD"
      assert_link "Edit account", href: edit_account_path(account)
      assert_link "Account details", href: account_path(account)
      assert_no_selector ".account-summary__sources"
    end
    assert_title "#{account.name} | Honeyledger", exact: true
  end

  test "a linked source shows its reported balance, with a marker only when it differs" do
    account = accounts(:linked_asset)
    account.update!(balance_minor: 100_000)

    visit account_transactions_path(account)

    within("#" + dom_id(account, :summary)) do
      assert_selector ".source-badge", text: "SimpleFIN"
      assert_text "Test Checking"
      assert_text "reports $1,000.00"
      assert_no_text "differs by"
    end

    simplefin_accounts(:linked_one).update!(balance: "1025.50")
    visit account_transactions_path(account)

    within("#" + dom_id(account, :summary)) do
      assert_text "reports $1,025.50"
      assert_selector ".marker", text: "(differs by $25.50)"
    end
  end

  test "a source reporting in another currency shows its own currency and no difference" do
    account = accounts(:linked_asset)
    account.update!(balance_minor: 100_000)
    simplefin_accounts(:linked_one).update!(currency: "EUR", balance: "900.00")

    visit account_transactions_path(account)

    within("#" + dom_id(account, :summary)) do
      assert_text "reports €900.00 EUR"
      assert_no_text "differs by"
    end
  end

  test "the unfiltered transactions page has no account summary" do
    visit transactions_path

    assert_selector "#transactions"
    assert_no_selector ".account-summary"
  end

  test "the summary balance updates live when a transaction is created on the page" do
    account = accounts(:asset_account)
    account.update!(balance_minor: 0)

    visit account_transactions_path(account)
    within("#" + dom_id(account, :summary)) { assert_text "$0.00" }

    fill_in "transaction[description]", with: "Summary live probe"
    select account.name, from: "transaction[src_account_id]"
    select accounts(:expense_account).name, from: "transaction[dest_account_id]"
    fill_in "transaction[amount]", with: "12.34"
    click_button "Create"

    within("#" + dom_id(account, :summary)) do
      assert_selector ".account-summary__amount--negative", text: "-$12.34"
    end
  end

  test "a source with holdings shows its cash and investments and a positions table" do
    simplefin_account = simplefin_accounts(:linked_one)
    simplefin_account.update!(balance: "1500.00")
    simplefin_account.holdings.create!(remote_id: "holding_2", symbol: "LOSS", name: "Sample Bond", currency: "USD",
      shares: 3, market_value_minor: 20_000, cost_basis_minor: 25_000)
    simplefin_account.holdings.create!(remote_id: "holding_3", name: "Sample Sweep", currency: "USD", shares: 100, market_value_minor: 10_000)
    account = accounts(:linked_asset)

    visit account_transactions_path(account)

    within("#" + dom_id(account, :summary)) do
      assert_no_selector ".account-summary__sources"
      within(".positions") do
        assert_selector "h2", text: "Positions SimpleFIN Test Checking"
        assert_selector "h2 .source-badge", text: "SimpleFIN"
        assert_text "reports $1,500.00"
        assert_text "($150.00 cash, $1,350.00 investments)"
        assert_equal [ "Symbol", "Name", "Shares", "Market Value", "Cost Basis", "Unrealized Gain", "Currency" ], all("th").map(&:text)
        rows = all("tbody tr").map { |row| row.all("td").map(&:text) }
        assert_equal [ "TEST", "Sample Fund", "10.5", "$1,050.00", "$998.80", "$51.20", "USD" ], rows[0]
        assert_equal [ "LOSS", "Sample Bond", "3", "$200.00", "$250.00", "-$50.00", "USD" ], rows[1]
        assert_equal [ "—", "Sample Sweep", "100", "$100.00", "—", "—", "USD" ], rows[2]
        assert_selector ".positions__gain--positive", text: "$51.20"
        assert_selector ".positions__gain--negative", text: "-$50.00"
      end
    end
  end

  test "a Lunch Flow source with holdings shows them the same way" do
    lunchflow_accounts(:linked_one).holdings.create!(symbol: "SMPL", name: "Sample Fund", currency: "USD", shares: 2, market_value_minor: 200_000)
    account = accounts(:lunchflow_linked_asset)

    visit account_transactions_path(account)

    assert_text "($500.00 cash, $2,000.00 investments)"
    within(".positions") { assert_text "SMPL" }
  end

  test "only the sources without holdings are listed above the positions" do
    account = accounts(:linked_asset)
    account.account_sources.create!(sourceable: lunchflow_accounts(:unlinked_one))
    lunchflow_accounts(:unlinked_one).update!(balance: "75.00", currency: "USD")

    visit account_transactions_path(account)

    within(".account-summary__sources") do
      assert_selector ".source-badge", text: "Lunch Flow", count: 1
      assert_text "reports $75.00"
      assert_no_text "SimpleFIN"
    end
    within(".positions") { assert_selector "h2 .source-badge", text: "SimpleFIN" }
  end

  test "a source with holdings but no reported balance still shows its badge and positions" do
    simplefin_accounts(:linked_one).update_columns(balance: nil)

    visit account_transactions_path(accounts(:linked_asset))

    within(".positions") do
      assert_selector "h2 .source-badge", text: "SimpleFIN"
      assert_text "Sample Fund"
      assert_no_text "reports"
    end
  end

  test "a source without holdings shows no split and no positions" do
    visit account_transactions_path(accounts(:lunchflow_linked_asset))

    assert_text "reports $2,500.00"
    assert_no_text "investments"
    assert_no_selector ".positions"
  end

  test "positions appear live when a refresh changes the holdings" do
    account = accounts(:lunchflow_linked_asset)
    visit account_transactions_path(account)
    assert_no_selector ".positions"
    # Every stream, not just one: the layout's sidebar stream connects separately.
    assert_selector "turbo-cable-stream-source[connected]", visible: :all, minimum: 1
    assert_no_selector "turbo-cable-stream-source:not([connected])", visible: :all

    lunchflow_account = lunchflow_accounts(:linked_one)
    lunchflow_account.update_holdings_snapshot do
      lunchflow_account.holdings.create!(symbol: "LIVE", name: "Sample Fund", currency: "USD", shares: 2, market_value_minor: 200_000)
    end

    within(".positions") { assert_text "LIVE" }
  end

  test "on a phone the positions table folds its extra columns under the others instead of scrolling" do
    simplefin_accounts(:linked_one).holdings.create!(remote_id: "holding_2", symbol: "LONG", currency: "USD",
      name: "Sample Total International Stock Index Fund Institutional", shares: "1203.4567",
      market_value_minor: 12_020_000, cost_basis_minor: 12_525_000)
    simplefin_accounts(:linked_one).update!(name: "L" * 100)
    page.driver.browser.manage.window.resize_to(390, 900)
    visit account_transactions_path(accounts(:linked_asset))

    within(".positions") do
      assert_no_selector "th", text: "Cost Basis"
      assert_text "10.5 shares"
      assert_text "Cost $998.80"
      assert_text "$51.20"
    end
    assert page.evaluate_script(<<~JS), "a folded fund name is cut off"
      [...document.querySelectorAll(".positions__detail--name")].every((name) => name.scrollWidth <= name.clientWidth)
    JS
    assert_not page_scrolls_sideways?, "the page scrolls sideways"
    assert page.evaluate_script(<<~JS), "the positions table scrolls sideways"
      (() => { const wrap = document.querySelector(".positions__wrap"); return wrap.scrollWidth - wrap.clientWidth <= 1 })()
    JS
  ensure
    page.driver.browser.manage.window.resize_to(1400, 1400)
  end

  private

    def page_scrolls_sideways?
      page.evaluate_script("document.documentElement.scrollWidth > document.documentElement.clientWidth")
    end

    def dom_id(...)
      ActionView::RecordIdentifier.dom_id(...)
    end
end
