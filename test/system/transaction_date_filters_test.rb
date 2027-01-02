require "application_system_test_case"

class TransactionDateFiltersTest < ApplicationSystemTestCase
  setup do
    sign_in_as(users(:one))
    transactions(:one).update_column(:transacted_at, Time.zone.local(2025, 1, 31, 23, 59))
    transactions(:two).update_column(:transacted_at, Time.zone.local(2025, 2, 1))
  end

  test "tablet date fields align with the other controls and stay inside the date column" do
    resize_viewport(1180, 820)
    visit transactions_path
    click_button "Filters"
    fill_in "Start date", with: Date.new(2025, 1, 31)

    preset_height = find_field("Date preset").rect.height
    assert_equal preset_height, find_field("Start date").rect.height
    assert_equal preset_height, find_field("End date").rect.height

    within("#new_transaction") do
      date = find_field("transaction[transacted_at]").rect
      assert_equal find_field("transaction[amount]").rect.height, date.height
      assert_operator date.x + date.width, :<=, find(".field-type").rect.x
    end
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
    assert_selector "turbo-frame#transactions[complete]:not([busy])", visible: :all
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
    create_with_held_response "Delayed payment"
    click_button "Filters"
    fill_in "Start date", with: ""
    fill_in "End date", with: Date.new(2025, 1, 31)
    click_button "Apply filters"
    assert_current_path transactions_path(to_date: "2025-01-31")
    assert_no_text "Salary Deposit"
    assert_selector "turbo-frame#transactions[complete]:not([busy])", visible: :all
    page.execute_script("window.releaseResponse()")
    assert_field "transaction[description]", with: ""
    assert_text "Grocery Store"
    assert_no_text "Delayed payment"
  end

  test "a delayed create cannot join a preset that has rolled over to another month" do
    travel_to Time.utc(2026, 1, 31, 23, 50)
    visit transactions_path(period: "this_month")
    create_with_held_response "Delayed payment"
    travel_back
    travel_to Time.utc(2026, 2, 1, 0, 10)
    click_button "Filters"
    click_button "Apply filters"
    assert_selector "#transactions template[data-dates='2026-02-01/2026-02-28']", visible: :all
    assert_selector "turbo-frame#transactions[complete]:not([busy])", visible: :all
    page.execute_script("window.releaseResponse()")
    assert_field "transaction[description]", with: ""
    assert_text "No matching transactions"
    assert_no_text "Delayed payment"
  end

  test "a delayed edit cannot remove a row from a preset that has rolled over to its month" do
    travel_to Time.utc(2026, 1, 31, 23, 50)
    transactions(:one).update_column(:transacted_at, Time.current)
    visit transactions_path(period: "this_month")
    within("#transaction_#{transactions(:one).id}") do
      find(".date-cell .cell-edit").click
      fill_in "transaction[transacted_at]", with: Time.utc(2026, 2, 1)
      hold_response { click_button "Save" }
    end
    travel_back
    travel_to Time.utc(2026, 2, 1, 0, 10)
    click_button "Filters"
    click_button "Apply filters"
    assert_selector "#transactions template[data-dates='2026-02-01/2026-02-28']", visible: :all
    assert_selector "turbo-frame#transactions[complete]:not([busy])", visible: :all
    assert_text "Grocery Store"

    # Turbo applies a stream one repaint after this event, so wait past that.
    page.evaluate_async_script(<<~JS)
      const done = arguments[0]
      document.addEventListener("turbo:before-stream-render", () => {
        requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(done, 50)))
      }, { once: true })
      window.releaseResponse()
    JS
    assert_text "Grocery Store"
  end

  test "editing an amount refreshes the totals of a list filtered only by date" do
    visit transactions_path(to_date: "2025-01-31")
    assert_selector "#transaction_search_summary", normalize_ws: true, text: "1 match Gross ledger amounts $50.00 USD"
    within("#transaction_#{transactions(:one).id}") do
      find(".description-cell .cell-edit").click
      fill_in "transaction[amount]", with: "20.01"
      click_button "Save"
    end
    assert_selector "#transaction_search_summary", normalize_ws: true, text: "1 match Gross ledger amounts $20.01 USD"
  end

  test "a preset left open past month end still drops a row that is edited" do
    travel_to Time.utc(2026, 1, 31, 23, 50)
    transactions(:one).update_column(:transacted_at, Time.current)
    visit transactions_path(period: "this_month")
    travel_back
    travel_to Time.utc(2026, 2, 1, 0, 10)
    within("#transaction_#{transactions(:one).id}") do
      find(".description-cell .cell-edit").click
      fill_in "transaction[description]", with: "Renamed payment"
      click_button "Save"
    end
    assert_text "No matching transactions"
    assert_equal "Renamed payment", transactions(:one).reload.description
  end

  test "merging and unmerging only list the transactions inside the dates" do
    withdrawal = transactions(:one)
    deposit = transactions(:two)
    withdrawal.update!(description: "January leg")
    deposit.update!(description: "February leg", dest_account: accounts(:linked_asset), amount_minor: withdrawal.amount_minor)
    visit transactions_path(from_date: "2025-01-31", to_date: "2025-02-01")
    all("#transactions .selection-checkbox", count: 2).each(&:click)
    click_button "Merge into Transfer"
    fill_in "merge_description", with: "March transfer"
    fill_in "merge_transacted_at", with: Time.zone.local(2025, 3, 1, 12)
    click_button "Confirm Merge"
    assert_text "No matching transactions"
    assert_no_text "March transfer"

    merged = withdrawal.reload.merged_into
    merged.update!(transacted_at: Time.zone.local(2025, 1, 31, 12))
    visit transactions_path(to_date: "2025-01-31")
    within("#transaction_#{merged.id}") do
      find(".menu-trigger").click
      accept_confirm { click_link "Unmerge" }
    end
    assert_selector "#transactions .transaction", count: 1, text: "January leg"
    assert_no_text "February leg"
    assert_no_text "March transfer"
  end

  private

    def create_with_held_response(description)
      fill_in "transaction[description]", with: description
      pick_account accounts(:asset_account).name, from: "From"
      pick_account accounts(:expense_account).name, from: "To"
      fill_in "transaction[amount]", with: "12.34"
      hold_response { click_button "Create" }
    end

    # Holds only the response to the write made in the block, after the database
    # write, until the page calls window.releaseResponse().
    def hold_response
      page.execute_script(<<~JS)
        const originalFetch = window.fetch
        window.fetch = async (...args) => {
          const response = await originalFetch(...args)
          if (!["GET", undefined].includes(args[1]?.method?.toUpperCase())) {
            window.fetch = originalFetch
            await new Promise(resolve => { window.releaseResponse = resolve })
          }
          return response
        }
      JS
      yield
      page.document.assert_selector("body") { page.evaluate_script("typeof window.releaseResponse === 'function'") }
    end

    # The form and the URL helpers put the parameters in different orders.
    def assert_filters(expected)
      assert_current_path(/\A\/transactions\?/) do |url|
        Rack::Utils.parse_query(url.query) == expected.stringify_keys
      end
    end
end
