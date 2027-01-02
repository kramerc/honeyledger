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

  test "a saved preset moves on to the new month with its query, account and excluded setting" do
    account = accounts(:asset_account)
    january = transactions(:one)
    january.update_columns(description: "January payment", transacted_at: Time.utc(2026, 1, 31, 23, 59))
    transactions(:two).update_columns(description: "February payment", transacted_at: Time.utc(2026, 2, 1), excluded_at: Time.current)
    january.dup.update!(description: "February fee", transacted_at: Time.utc(2026, 2, 1))
    january.dup.update!(description: "February payment elsewhere", src_account: accounts(:linked_asset), transacted_at: Time.utc(2026, 2, 1))

    travel_to Time.utc(2026, 1, 31, 23, 50)
    visit account_transactions_path(account, q: "payment", show_excluded: 1)
    click_button "Filters"
    select "This month", from: "Date preset"
    click_button "Apply filters"
    assert_button "This month"
    assert_equal [ "January payment" ], all("#transactions .description-cell", count: 1).map(&:text)
    assert_selector "#transaction_search_summary", normalize_ws: true, text: "1 match Gross ledger amounts $50.00 USD"
    save_search "Monthly payments"

    travel_back
    travel_to Time.utc(2026, 2, 1, 0, 10)
    click_link "Monthly payments"
    assert_button "This month"
    assert_equal [ "February payment" ], all("#transactions .description-cell", count: 1).map(&:text)
    assert_selector "#transaction_search_summary", normalize_ws: true, text: "1 match Gross ledger amounts $2,500.00 USD"
    assert_field "Search transactions", with: "payment"
    assert_link "Hide excluded transactions"
    assert_current_path account_transactions_path(account), ignore_query: true
  end

  test "saving keeps the applied custom dates, not unapplied changes, and replaces earlier ones" do
    transactions(:one).update_column(:transacted_at, Time.utc(2025, 1, 31, 23, 59))
    transactions(:two).update_column(:transacted_at, Time.utc(2025, 2, 1))
    # The page was rendered with a preset; the saved form's hidden field must go.
    visit transactions_path(period: "this_month")
    click_button "Filters"
    fill_in "End date", with: Date.new(2025, 1, 31)
    click_button "Apply filters"
    assert_current_path transactions_path(to_date: "2025-01-31")
    assert_text "Grocery Store"
    fill_in "Start date", with: Date.new(2025, 1, 1)
    save_search "Until January"

    click_link "Until January"
    assert_current_path transactions_path(to_date: "2025-01-31")
    assert_button "Through 2025-01-31"
    assert_text "Grocery Store"
    assert_no_text "Salary Deposit"
    assert_selector "#transaction_search_summary", normalize_ws: true, text: "1 match Gross ledger amounts $50.00 USD"
  end

  private

    def save_search(name)
      find("summary", text: "Saved searches").click
      fill_in "Search name", with: name
      click_button "Save search"
      assert_link name
    end
end
