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

  test "an unfinished date never blocks a text search and is checked on Apply" do
    visit transactions_path
    click_button "Filters"
    find_field("Start date").send_keys("01")
    click_button "Apply filters"
    assert_selector "input[name=from_date]:focus"
    assert_current_path transactions_path

    # The panel is open: typing keeps the focus and the unfinished date.
    fill_in "Search transactions", with: "Salary"
    assert_current_path transactions_path(q: "Salary")
    assert_no_text "Grocery Store"
    assert_selector "input[name=q]:focus"
    assert page.evaluate_script("document.querySelector('[name=from_date]').validity.badInput")

    # Closed, the browser could not even point at the field it rejected.
    click_button "Filters"
    fill_in "Search transactions", with: "Grocery"
    find_field("Search transactions").send_keys(:enter)
    assert_current_path transactions_path(q: "Grocery")
    assert_text "Grocery Store"
    find_field("Search transactions").send_keys(:escape)
    assert_current_path transactions_path
    assert_text "Salary Deposit"
  end

  test "date changes wait for Apply filters while other conditions change" do
    visit transactions_path(q: "Salary", to_date: "2025-03-01")
    click_button "Filters"
    select "This month", from: "Date preset"
    click_button "Remove text filter Salary", enable_aria_label: true
    assert_current_path transactions_path(to_date: "2025-03-01")
    assert_text "Grocery Store"
    assert_select "Date preset", selected: "This month"

    find_field("Search transactions").send_keys("Grocery", :enter)
    assert_filters q: "Grocery", to_date: "2025-03-01"
    assert_no_text "Salary Deposit"
    click_button "Apply filters"
    assert_filters q: "Grocery", period: "this_month"
    assert_text "No matching transactions"
  end

  test "searching from an invalid bookmark keeps the error, and removing the dates keeps focus" do
    visit transactions_path(from_date: "2025-02-30", to_date: "2025-03-31")
    assert_text "Enter valid dates in YYYY-MM-DD format."
    fill_in "Search transactions", with: "Salary"
    assert_filters q: "Salary", from_date: "2025-02-30", to_date: "2025-03-31"
    assert_text "Enter valid dates in YYYY-MM-DD format."
    assert_no_selector "#transactions .transaction"

    find_button("Remove date filter Invalid dates", enable_aria_label: true).send_keys(:enter)
    assert_current_path transactions_path(q: "Salary")
    assert_text "Salary Deposit"
    assert_no_selector "[role=alert]"
    assert_equal "Filters", page.evaluate_script("document.activeElement.textContent.trim()")
  end

  test "a delayed create cannot insert into a list showing different dates" do
    visit transactions_path(from_date: "2025-01-01")
    fill_in "transaction[description]", with: "Delayed payment"
    pick_account accounts(:asset_account).name, from: "From"
    pick_account accounts(:expense_account).name, from: "To"
    fill_in "transaction[amount]", with: "12.34"

    # Hold only the response, after the database write.
    page.execute_script(<<~JS)
      const originalFetch = window.fetch
      window.fetch = async (...args) => {
        const response = await originalFetch(...args)
        if (args[1]?.method?.toUpperCase() === "POST" && new URL(response.url).pathname === "/transactions") {
          window.fetch = originalFetch
          await new Promise(resolve => { window.releaseCreate = resolve })
        }
        return response
      }
    JS
    click_button "Create"
    assert_selector("body") { page.evaluate_script("typeof window.releaseCreate === 'function'") }
    click_button "Filters"
    fill_in "Start date", with: ""
    fill_in "End date", with: Date.new(2025, 1, 31)
    click_button "Apply filters"
    assert_current_path transactions_path(to_date: "2025-01-31")
    assert_no_text "Salary Deposit"
    assert_selector "turbo-frame#transactions[complete]:not([busy])", visible: :all
    page.execute_script("window.releaseCreate()")
    assert_field "transaction[description]", with: ""
    assert_text "Grocery Store"
    assert_no_text "Delayed payment"
  end

  private

    # The form and the URL helpers put the parameters in different orders.
    def assert_filters(expected)
      assert_current_path(/\A\/transactions\?/) do |url|
        Rack::Utils.parse_query(url.query) == expected.stringify_keys
      end
    end
end
