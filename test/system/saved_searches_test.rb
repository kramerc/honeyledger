require "application_system_test_case"

class SavedSearchesTest < ApplicationSystemTestCase
  setup do
    sign_in_as(users(:one))
  end

  test "save a live account search, rename, reopen against current data and delete" do
    users(:two).saved_searches.create!(search_name: "Private search")
    account = accounts(:asset_account)
    visit account_transactions_path(account, show_excluded: 1)
    fill_in "Search transactions", with: "Updated"
    assert_text "No matching transactions"
    find("summary", text: "Saved searches").click
    fill_in "Search name", with: "Payments"
    click_button "Save search"
    assert_link "Payments"
    assert_no_text "Private search"
    click_link "Rename"
    fill_in "Search name", with: "Recent payments"
    click_button "Rename search"
    transactions(:one).update_columns(description: "Updated payment", excluded_at: Time.current)
    click_link "Recent payments"
    assert_current_path account_transactions_path(account, q: "Updated", show_excluded: 1)
    assert_text "Updated payment"
    assert_no_text "Salary Deposit"
    find("summary", text: "Saved searches").click
    click_link "View saved searches"
    accept_confirm { click_button "Delete" }
    assert_text "No saved searches yet"
  end

  test "correcting a rejected name keeps the search and its account" do
    account = accounts(:asset_account)
    visit account_transactions_path(account, q: "Payment", show_excluded: 1)
    find("summary", text: "Saved searches").click
    fill_in "Search name", with: "  "
    click_button "Save search"
    assert_text "Search name can't be blank"
    assert_link "Cancel", class: "button"
    fill_in "Search name", with: "Payments"
    click_button "Save search"
    click_link "Payments"
    assert_current_path account_transactions_path(account, q: "Payment", show_excluded: 1)
  end

  test "phone saves the cleared query and warns if the account disappears" do
    resize_viewport(390, 700)
    account = users(:one).accounts.create!(name: "Temporary", kind: :asset, currency: currencies(:usd))
    visit account_transactions_path(account, q: "Old")
    find_field("Search transactions").send_keys(:escape)
    assert_current_path account_transactions_path(account)
    find("summary", text: "Saved searches").click
    assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
    fill_in "Search name", with: "All activity"
    click_button "Save search"
    click_link "All activity"
    assert_current_path account_transactions_path(account)
    visit saved_searches_path
    account.destroy!
    click_link "All activity"
    assert_text "account is no longer available"
    assert_current_path saved_searches_path
  end
end
