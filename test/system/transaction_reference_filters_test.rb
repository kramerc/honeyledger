require "application_system_test_case"

class TransactionReferenceFiltersTest < ApplicationSystemTestCase
  setup do
    sign_in_as(users(:one))
    @category = users(:one).categories.create!(name: "Travel")
    transactions(:two).update!(category: nil)
  end

  test "apply, remove one choice, save and reopen multiple categories and accounts" do
    visit account_transactions_path(accounts(:asset_account), to_date: Date.current, show_excluded: 1)
    click_button "Filters"
    within("[data-filter-name=account_ids]") do
      fill_in "Find account options", enable_aria_label: true, with: "expense"
      assert_no_field "Revenue Account (revenue)"
      check "Expense Account (expense)"
      fill_in "Find account options", enable_aria_label: true, with: ""
      check "Revenue Account (revenue)"
    end
    within("[data-filter-name=category_ids]") do
      check "Uncategorized"
      check "MyString"
      check "Travel"
    end
    click_button "Apply filters"
    assert_button "Account: Expense Account"
    assert_selector "#transaction_search_summary", text: "2 matches"
    check "Asset Account (asset)", match: :first
    fill_in "Start date", with: Date.tomorrow
    click_button "Account: Revenue Account"
    assert_no_button "Account: Revenue Account"
    assert_no_text "Salary Deposit"
    assert_selector "#transaction_search_summary", text: "$50.00"
    assert_field "Start date", with: Date.tomorrow.iso8601
    find("summary", text: "Saved searches").click
    fill_in "Search name", with: "  "
    click_button "Save search"
    assert_text "Search name can't be blank"
    fill_in "Search name", with: "Choices"
    click_button "Save search"
    click_link "Choices"
    assert_button "Category: Travel"
    assert_button "Category: MyString"
    assert_button "Category: Uncategorized"
    assert_button "Account: Expense Account"
    assert_no_button "Account: Asset Account"
    assert_link "Hide excluded transactions"
    assert_text "Grocery Store"
    assert_no_text "Salary Deposit"
    click_button "Filters"
    assert_checked_field "Travel"
    assert_field "Start date", with: ""
    click_button "Account: Expense Account"
    assert_text "Salary Deposit"
    click_button "Clear all"
    assert_current_path account_transactions_path(accounts(:asset_account), show_excluded: 1)
    assert_unchecked_field "Travel"
    @category.destroy!
    visit saved_searches_path
    click_link "Choices"
    assert_text "category is no longer available"
    assert_current_path saved_searches_path
  end

  test "applying changes preserves missing IDs until explicitly removed" do
    @category.destroy!
    visit transactions_path(category_ids: [ @category.id ], account_ids: [ accounts(:two).id ])
    click_button "Filters"
    fill_in "End date", with: Date.current
    click_button "Apply filters"
    assert_button "Through #{Date.current}"
    assert_button "Account: Unavailable account"
    assert_button "Category: Unavailable category"
    assert_text "No matching transactions"
    click_button "Category: Unavailable category"
    assert_no_button "Category: Unavailable category"
    assert_text "No matching transactions"
    click_button "Clear all"
    assert_current_path transactions_path
    assert_text "Grocery Store"
  end

  test "the closed panel defers account boxes and chips distinguish account kinds" do
    accounts(:expense_account).update!(name: "Sample Vendor")
    accounts(:revenue_account).update!(name: "Sample Vendor")
    visit transactions_path(account_ids: [ accounts(:expense_account).id, accounts(:revenue_account).id ])
    assert_no_selector "#transaction-filter-panel [name='account_ids[]']", visible: :all
    assert_button "Account: Sample Vendor (expense)"
    assert_button "Account: Sample Vendor (revenue)"
    click_button "Filters"
    within("[data-filter-name=account_ids]") do
      assert_checked_field "Sample Vendor (expense)"
      assert_checked_field "Sample Vendor (revenue)"
    end
  end

  test "rapid chip removals and text after Apply build on the in-flight search" do
    visit transactions_path(account_ids: [ accounts(:asset_account).id, accounts(:expense_account).id, accounts(:revenue_account).id ])
    hold_next_search
    click_button "Account: Asset Account"
    click_button "Account: Expense Account"
    assert_current_path transactions_path(account_ids: [ accounts(:revenue_account).id ])
    assert_no_button "Account: Asset Account"
    assert_no_button "Account: Expense Account"
    click_button "Filters"
    check "Uncategorized"
    hold_next_search
    click_button "Apply filters"
    find_field("Search transactions").send_keys("Salary", :enter)
    assert_button "Salary"
    assert_button "Category: Uncategorized"
    assert_text "Salary Deposit"
  end

  test "a category edit removes the row and refreshes totals" do
    visit transactions_path(category_ids: [ categories(:one).id, @category.id ])
    within("#transaction_#{transactions(:one).id}") do
      find(".category-cell .cell-edit").click
      select "", from: "transaction[category_id]"
      click_button "Save"
    end
    assert_no_text "Grocery Store"
    assert_selector "#transaction_search_summary", text: "0 matches"
    assert_nil transactions(:one).reload.category_id
  end

  test "phone supports directional choices and changing text without applying a draft" do
    resize_viewport(390, 800)
    visit transactions_path
    click_button "Filters"
    within("[data-filter-name=from_account_ids]") { check "Asset Account (asset)" }
    within("[data-filter-name=to_account_ids]") { check "Expense Account (expense)" }
    click_button "Apply filters"
    assert_button "From: Asset Account"
    assert_button "To: Expense Account"
    assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
    check "Uncategorized"
    fill_in "Search transactions", with: "Grocery"
    assert_button "Grocery"
    assert_text "Grocery Store"
    assert_no_button "Category: Uncategorized"
    click_link "Show excluded transactions"
    assert_button "From: Asset Account"
    assert_button "To: Expense Account"
  end

  private
    def hold_next_search
      page.execute_script(<<~JS)
        const original = window.fetch
        window.fetch = (url, options) => {
          if (new Headers(options.headers).get("Turbo-Frame") !== "transactions") return original(url, options)
          window.fetch = original
          return new Promise((resolve, reject) => {
            options.signal.addEventListener("abort", () => reject(options.signal.reason))
          })
        }
      JS
    end
end
