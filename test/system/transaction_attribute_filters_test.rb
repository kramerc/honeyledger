require "application_system_test_case"

class TransactionAttributeFiltersTest < ApplicationSystemTestCase
  setup do
    sign_in_as(users(:one))
    transactions(:one).transaction_sources.create!(sourceable: simplefin_transactions(:transaction_one))
    transactions(:one).transaction_sources.create!(sourceable: lunchflow_transactions(:transaction_one))
  end

  test "save and reopen applied filters, then marking the row uncleared removes it and refreshes totals" do
    account = accounts(:asset_account)
    visit account_transactions_path(account, q: "Asset", from_date: "2020-01-01", show_excluded: 1)
    click_button "Filters"
    fill_in "Minimum amount", with: "20"
    select "USD", from: "Currency"
    select "↓ Withdrawal", from: "Transaction type"
    select "Cleared", from: "Cleared status"
    within("[data-filter-name=from_account_ids]") { check "Asset Account (asset)" }
    check "MyString"
    check "SimpleFIN"
    check "Lunch Flow"
    click_button "Apply filters"
    assert_selector "#transaction_search_summary", normalize_ws: true, text: "1 match Gross ledger amounts $50.00 USD"
    assert_no_text "Salary Deposit"
    uncheck "SimpleFIN"
    find("summary", text: "Saved searches").click
    fill_in "Search name", with: "Selected purchases"
    click_button "Save search"
    click_link "Selected purchases"
    assert_current_path account_transactions_path(account, q: "Asset", from_date: "2020-01-01", show_excluded: 1,
      min_amount: "20", currency: "USD", transaction_type: "withdrawal", cleared_status: "cleared", sources: %w[simplefin lunchflow],
      from_account_ids: [ account.id ], category_ids: [ categories(:one).id ])
    click_button "Filters"
    assert_select "Transaction type", selected: "↓ Withdrawal"
    assert_select "Cleared status", selected: "Cleared"
    within("[data-filter-name=from_account_ids]") { assert_checked_field "Asset Account (asset)" }
    assert_checked_field "MyString"
    assert_checked_field "SimpleFIN"
    assert_checked_field "Lunch Flow"
    assert_text "Grocery Store"
    find("#transactions .cleared-toggle button").click
    assert_text "No matching transactions"
    assert_selector "#transaction_search_summary", text: "0 matches"
    assert_nil transactions(:one).reload.cleared_at
  end

  test "phone chips remove just one applied selection and preserve panel drafts" do
    resize_viewport(390, 800)
    visit transactions_path(sources: %w[manual csv], transaction_type: "deposit", cleared_status: "cleared")
    assert_text "Salary Deposit"
    click_button "Filters"
    assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
    select "Uncleared", from: "Cleared status"
    fill_in "Start date", with: Date.new(2025, 1, 1)
    click_button "Manual"
    assert_text "No matching transactions"
    assert_checked_field "CSV"
    assert_unchecked_field "Manual"
    assert_select "Cleared status", selected: "Uncleared"
    assert_field "Start date", with: "2025-01-01"
    click_button "CSV"
    assert_text "Salary Deposit"
    click_button "↑ Deposit"
    assert_text "Grocery Store"
    assert_current_path transactions_path(cleared_status: "cleared")
    click_button "Clear all"
    assert_current_path transactions_path
    assert_select "Cleared status", selected: "Any status"
    assert_field "Start date", with: ""
  end

  test "a single source in a bookmark saves as a source list" do
    visit transactions_path(sources: "simplefin")
    assert_no_text "Salary Deposit"
    find("summary", text: "Saved searches").click
    fill_in "Search name", with: "Imported"
    click_button "Save search"
    click_link "Imported"
    assert_current_path transactions_path(sources: %w[simplefin])
    assert_text "Grocery Store"
    assert_no_text "Salary Deposit"
  end

  test "saving a malformed status keeps the error instead of reopening the entire ledger" do
    visit transactions_path(cleared_status: [ "unclear" ])
    assert_button "Invalid cleared status"
    find("summary", text: "Saved searches").click
    fill_in "Search name", with: "Invalid bookmark"
    click_button "Save search"
    click_link "Invalid bookmark"
    assert_button "Invalid cleared status"
    assert_no_text "Grocery Store"
  end

  test "unknown status shows an error and can be removed" do
    visit transactions_path(cleared_status: "unclear")
    assert_selector "[role=alert]", text: "Choose a valid transaction type"
    assert_no_text "Grocery Store"
    click_button "Invalid cleared status"
    assert_text "Grocery Store"
    assert_current_path transactions_path
  end

  test "a failed search leaves the next search on the displayed filters" do
    visit transactions_path(transaction_type: "deposit")
    click_button "Filters"
    page.execute_script(<<~JS)
      const original = window.fetch
      window.fetch = async () => {
        window.fetch = original
        throw new TypeError("Network error")
      }
    JS
    click_button "↑ Deposit"
    assert_select "Transaction type", selected: "↑ Deposit"
    find_field("Search transactions").send_keys("Asset", :enter)
    assert_text "Salary Deposit"
    assert_no_text "Grocery Store"
    assert_button "↑ Deposit"
    assert_button "Asset"
  end

  test "removing two chips before the first response keeps both removed" do
    visit transactions_path(sources: %w[manual csv], transaction_type: "deposit")
    assert_text "Salary Deposit"
    hold_next_search { click_button "Manual" }
    click_button "↑ Deposit"
    assert_current_path transactions_path(sources: %w[csv])
    assert_text "No matching transactions"
    assert_no_button "Manual"
  end

  test "removing a chip while Apply is pending keeps the submitted status" do
    visit transactions_path(transaction_type: "deposit")
    click_button "Filters"
    select "Cleared", from: "Cleared status"
    hold_next_search { click_button "Apply filters" }
    click_button "↑ Deposit"
    assert_current_path transactions_path(cleared_status: "cleared")
    assert_text "Grocery Store"
  end

  test "an old chip cannot remove its pending replacement" do
    visit transactions_path(transaction_type: "deposit", sources: %w[manual simplefin])
    click_button "Filters"
    select "↓ Withdrawal", from: "Transaction type"
    hold_next_search { click_button "Apply filters" }
    click_button "↑ Deposit"
    click_button "Manual"
    assert_button "↓ Withdrawal"
    assert_text "Grocery Store"
    assert_no_button "Manual"
  end

  private
    def hold_next_search
      page.execute_script(<<~JS)
        const original = window.fetch
        window.fetch = async (...args) => {
          window.fetch = original
          await new Promise(resolve => args[1].signal.addEventListener("abort", resolve, { once: true }))
          return original(...args)
        }
      JS
      yield
      assert_selector "form.transaction-filters[aria-busy=true]"
    end
end
