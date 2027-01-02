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
    select "↓ Withdrawal", from: "Transaction type"
    select "Cleared", from: "Cleared status"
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
      transaction_type: "withdrawal", cleared_status: "cleared", sources: %w[simplefin lunchflow])
    click_button "Filters"
    assert_select "Transaction type", selected: "↓ Withdrawal"
    assert_select "Cleared status", selected: "Cleared"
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
end
