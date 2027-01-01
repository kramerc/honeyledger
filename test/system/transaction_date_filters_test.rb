require "application_system_test_case"

class TransactionDateFiltersTest < ApplicationSystemTestCase
  setup do
    sign_in_as(users(:one))
    transactions(:one).update_column(:transacted_at, Time.zone.local(2025, 1, 31, 23, 59))
    transactions(:two).update_column(:transacted_at, Time.zone.local(2025, 2, 1))
  end

  test "custom dates replace a preset, show range errors and survive browser navigation" do
    visit transactions_path
    click_button "Filters"
    select "This month", from: "Date preset"
    click_button "Apply filters"
    assert_current_path transactions_path(period: "this_month")
    assert_button "This month"
    fill_in "Start date", with: Date.new(2025, 2, 1)
    fill_in "End date", with: Date.new(2025, 1, 31)
    click_button "Apply filters"
    assert_text "Start date must be on or before end date."
    assert_no_selector "#transactions .transaction"
    fill_in "Start date", with: Date.new(2025, 1, 31)
    click_button "Apply filters"
    assert_text "Grocery Store"
    assert_no_text "Salary Deposit"
    assert_no_selector "[role=alert]"
    assert_selector "turbo-frame#transactions[complete]:not([busy])", visible: :all
    click_button "Clear all"
    assert_current_path transactions_path
    assert_text "Salary Deposit"
    page.go_back
    assert_text "Grocery Store"
    assert_no_text "Salary Deposit"
    assert_text "2025-01-31 to 2025-01-31"
    click_button "Filters" unless page.has_field?("Start date", wait: 0)
    assert_field "Start date", with: "2025-01-31"
    assert_field "End date", with: "2025-01-31"
  end

  test "phone bookmark lets a single condition be removed within the account and excluded setting" do
    resize_viewport(390, 700)
    account = accounts(:asset_account)
    transactions(:two).update_column(:excluded_at, Time.current)
    visit account_transactions_path(account, q: "Salary", to_date: "2025-01-31", show_excluded: 1)
    assert_text "No matching transactions"
    click_button "Filters"
    assert_field "End date", with: "2025-01-31"
    assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
    click_button "Filters"
    click_button "Through 2025-01-31"
    assert_text "Salary Deposit"
    assert_no_text "Grocery Store"
    assert_field "Search transactions", with: "Salary"
    assert_no_button "Through 2025-01-31"
    click_button "Clear all"
    assert_current_path account_transactions_path(account, show_excluded: 1)
    assert_text "Grocery Store"
    assert_text "Salary Deposit"
  end

  test "date filtering applies to lazy pages and removes an edited row outside the range" do
    transactions(:one).dup.update!(description: "Earlier payment", transacted_at: Time.zone.local(2024, 12, 31))
    Transaction::Page.stub(:size, 1) do
      visit transactions_path(q: "Asset Account", from_date: "2025-01-01")
      assert_text "Grocery Store"
      assert_text "Salary Deposit"
      assert_no_text "Earlier payment"
      within(".active-filters") { click_button "Asset Account" }
      assert_current_path transactions_path(from_date: "2025-01-01")
      assert_selector "#transactions_end", visible: :all
      within("#transaction_#{transactions(:one).id}") do
        find(".date-cell .cell-edit").click
        fill_in "transaction[transacted_at]", with: Time.zone.local(2024, 12, 30)
        click_button "Save"
      end
      assert_no_text "Grocery Store"
      assert_text "Salary Deposit"
      assert_text "From 2025-01-01"
    end
  end
end
