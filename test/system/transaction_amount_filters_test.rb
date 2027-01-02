require "application_system_test_case"

class TransactionAmountFiltersTest < ApplicationSystemTestCase
  setup { sign_in_as(users(:one)) }

  test "save and reopen applied amounts with dates, text, currency and account" do
    account = accounts(:asset_account)
    visit account_transactions_path(account, q: "Asset", from_date: "2020-01-01", show_excluded: 1)
    click_button "Filters"
    fill_in "Exact amount", with: "12"
    fill_in "Minimum amount", with: "49.999"
    fill_in "Maximum amount", with: "50.00"
    assert_field "Exact amount", with: ""
    select "USD", from: "Currency"
    click_button "Apply filters"
    assert_selector "#transaction_search_summary", text: "1 match"
    assert_text "Grocery Store"
    assert_no_text "Salary Deposit"
    fill_in "Exact amount", with: "2500"
    assert_field "Minimum amount", with: ""
    assert_field "Maximum amount", with: ""
    find("summary", text: "Saved searches").click
    fill_in "Search name", with: "Charges"
    click_button "Save search"
    click_link "Charges"
    assert_current_path account_transactions_path(account, q: "Asset", from_date: "2020-01-01", show_excluded: 1,
      min_amount: "49.999", max_amount: "50.00", currency: "USD")
    assert_text "Grocery Store"
    assert_no_text "Salary Deposit"
    click_button "Filters"
    assert_field "Minimum amount", with: "49.999"
    assert_select "Currency", selected: "USD"
  end

  test "phone errors and independent removal preserve other applied filters and pending edits" do
    resize_viewport(390, 844)
    visit transactions_path(min_amount: "20", max_amount: "10", currency: "USD")
    assert_text "Minimum amount must be at most the maximum amount."
    assert_no_selector "#transaction_search_summary"
    click_button "Filters"
    fill_in "Exact amount", with: "oops"
    click_button "Apply filters"
    assert_text "Enter amounts as non-negative decimals"
    fill_in "Exact amount", with: "50"
    click_button "Apply filters"
    assert_text "Grocery Store"
    assert_no_text "Salary Deposit"
    assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
    fill_in "Exact amount", with: "2500"
    click_button "Remove currency filter USD", enable_aria_label: true
    assert_current_path transactions_path(exact_amount: "50")
    assert_field "Exact amount", with: "2500"
    assert_text "Grocery Store"
    click_button "Amount 50"
    assert_current_path transactions_path
    assert_text "Salary Deposit"
    assert_field "Exact amount", with: ""
  end

  test "merging and unmerging keep the pasted amount, currency and matching totals" do
    transactions(:two).update!(dest_account: accounts(:linked_asset), amount_minor: 5000)
    transactions(:one).dup.update!(description: "Outside range", amount_minor: 5001)
    path = transactions_path(exact_amount: "$50.00", currency: "USD")
    visit path
    all("#transactions .selection-checkbox", count: 2).each(&:click)
    click_button "Merge into Transfer"
    fill_in "merge_description", with: "Combined payment"
    click_button "Confirm Merge"
    assert_selector "#transactions .transaction", count: 1, text: "Combined payment"
    assert_selector "#transaction_search_summary", text: "1 match Gross ledger amounts $50.00 USD", normalize_ws: true
    assert_current_path path

    within("#transaction_#{transactions(:one).reload.merged_into_id}") do
      find(".menu-trigger").click
      accept_confirm { click_link "Unmerge" }
    end
    assert_selector "#transaction_search_summary", text: "2 matches Gross ledger amounts $100.00 USD", normalize_ws: true
    assert_text "Grocery Store"
    assert_text "Salary Deposit"
    assert_no_text "Outside range"
    assert_no_text "Combined payment"
    assert_current_path path
  end

  test "lazy pages, totals and inline edits use the same amount filter" do
    transactions(:one).dup.update!(description: "Older charge", transacted_at: 10.days.ago)
    Transaction::Page.stub(:size, 1) do
      visit transactions_path(exact_amount: "50", currency: "USD")
      assert_selector "#transaction_search_summary", text: "2 matches Gross ledger amounts $100.00 USD", normalize_ws: true
      assert_text "Older charge"
      assert_no_text "Salary Deposit"
      within("#transaction_#{transactions(:one).id}") do
        find(".description-cell .cell-edit").click
        fill_in "transaction[amount]", with: "50.01"
        click_button "Save"
      end
      assert_no_text "Grocery Store"
      assert_selector "#transaction_search_summary", text: "1 match Gross ledger amounts $50.00 USD", normalize_ws: true
      assert_current_path transactions_path(exact_amount: "50", currency: "USD")
      click_button "Clear all"
      assert_current_path transactions_path
      assert_text "Salary Deposit"
    end
  end
end
