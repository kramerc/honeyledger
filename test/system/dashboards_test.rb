require "application_system_test_case"

class DashboardsTest < ApplicationSystemTestCase
  include ActiveJob::TestHelper

  test "signed out, the home page offers login and sign-up" do
    visit root_path

    assert_title "Honeyledger", exact: true
    assert_link "Login"
    assert_link "Sign up"
    assert_no_text "Needs attention"
  end

  test "shows what needs attention, net worth, and recent transactions" do
    user = users(:one)
    user.lunchflow_connection.update!(error: "Invalid API key", refreshed_at: 1.hour.ago)
    Transaction.create!(user: user, src_account: accounts(:asset_account), dest_account: accounts(:expense_account),
      description: "Sample Vendor purchase", amount_minor: 1_250, currency: currencies(:usd), transacted_at: Time.current)
    # After the transaction, whose callback would otherwise move the balance.
    accounts(:asset_account).update_column(:balance_minor, 123_456)
    accounts(:liability_account).update_column(:balance_minor, -23_456)

    sign_in_as(user)

    assert_current_path dashboard_path
    assert_title "Dashboard | Honeyledger", exact: true
    within("section", text: "Needs attention") do
      assert_selector ".dashboard__attention-item--error", text: "Lunch Flow: Invalid API key"
      click_link "Lunch Flow: Invalid API key"
    end
    assert_current_path integrations_path

    visit dashboard_path
    within(".dashboard__net-worth") do
      within("tr", text: "USD") do
        assert_text "$1,234.56"
        assert_text "-$234.56"
        assert_selector ".dashboard__net--positive", text: "$1,000.00"
      end
    end
    within(".dashboard__recent") do
      within("tr", text: "Sample Vendor purchase") do
        assert_text Time.current.strftime("%Y-%m-%d")
        assert_selector "td[title='Asset Account → Expense Account']", text: "Asset Account → Expense Account"
        assert_selector "td.numeric", text: "$12.50 USD"
        assert_selector "td.dashboard__type-column", text: "Withdrawal"
        # The phone stand-in under the amount stays hidden on wider screens.
        assert_no_selector ".dashboard__phone-type", visible: true
      end
    end
    assert_link "View all transactions", href: transactions_path
  end

  test "a stale connection can be refreshed from the dashboard" do
    user = users(:one)
    user.lunchflow_connection.update!(error: "Invalid API key", refreshed_at: 1.hour.ago)
    user.simplefin_connection.update!(refreshed_at: 5.days.ago)
    sign_in_as(user)

    within("section", text: "Needs attention") do
      within(".dashboard__attention-item", text: "Lunch Flow: Invalid API key") do
        assert_no_button "Refresh now"
      end
      within(".dashboard__attention-item", text: "SimpleFIN was last refreshed 5 days ago") do
        assert_selector "button[aria-label='Refresh now: SimpleFIN']"
        click_button "Refresh now"
      end
    end

    assert_text "SimpleFIN refresh enqueued."
    assert_current_path dashboard_path
    within(".dashboard__attention-item", text: "SimpleFIN was last refreshed 5 days ago") do
      assert_button "Refresh queued", disabled: true
      assert_selector "button[aria-label='Refresh queued: SimpleFIN']"
    end

    # The queued state survives a reload, until the job records its run.
    visit dashboard_path
    within(".dashboard__attention-item", text: "SimpleFIN was last refreshed 5 days ago") do
      assert_button "Refresh queued", disabled: true
    end
  end

  test "a finished refresh updates the dashboard without a reload" do
    user = users(:one)
    user.lunchflow_connection.update!(error: nil, refreshed_at: 1.hour.ago)
    user.simplefin_connection.update!(refreshed_at: 5.days.ago)
    user.simplefin_connection.mark_refresh_requested
    sign_in_as(user)

    assert_button "Refresh queued", disabled: true
    # Wait for the page's own subscription before the job's broadcast goes out.
    # The sidebar keeps a separate one outside <main>.
    within("main") { assert_selector "turbo-cable-stream-source[connected]", visible: :all }

    perform_enqueued_jobs { user.simplefin_connection.update!(refreshed_at: Time.current) }

    assert_no_text "SimpleFIN was last refreshed"
    assert_no_button "Refresh queued"
  end

  test "an open dashboard brings Refresh now back when a queued refresh never reports in" do
    user = users(:one)
    user.lunchflow_connection.update!(error: nil, refreshed_at: 1.hour.ago)
    user.simplefin_connection.update!(refreshed_at: 5.days.ago)
    user.simplefin_connection.mark_refresh_requested
    queued_until = user.simplefin_connection.refresh_queued_until
    sign_in_as(user)

    within(".dashboard__attention-item", text: "SimpleFIN was last refreshed 5 days ago") do
      assert_button "Refresh queued", disabled: true
      assert_selector "form[data-controller='reload-at'][data-reload-at-time-value='#{queued_until.iso8601}']", visible: :all

      # Expire the server's request before advancing the browser's timer.
      user.simplefin_connection.update_column(:refresh_requested_at, RefreshTrackable::QUEUED_FOR.ago - 1.second)
      page.execute_script(<<~JS)
        document.querySelector("form[data-controller='reload-at']").setAttribute(
          "data-reload-at-time-value", new Date(Date.now() - 2000).toISOString()
        )
      JS
      using_wait_time(20) { assert_button "Refresh now", disabled: false }
    end
  end

  test "on a phone a long wallet name wraps instead of pushing Refresh now off screen" do
    user = User.create!(email: "wallet@example.com", password: "password123")
    user.blockchain_connections.create!(chain: "bitcoin", name: "W" * 100,
      identifier: "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4", refreshed_at: 5.days.ago)
    sign_in_as(user)
    page.driver.browser.manage.window.resize_to(390, 900)

    within(".dashboard__attention-item", text: "was last refreshed") do
      assert_button "Refresh now"
    end
    assert page.evaluate_script(<<~JS), "Refresh now overflows the viewport"
      document.querySelector(".dashboard__attention-item .button").getBoundingClientRect().right <= document.documentElement.clientWidth
    JS
  ensure
    page.driver.browser.manage.window.resize_to(1400, 1400)
  end

  test "a user with nothing to fix sees that everything is in sync" do
    user = User.create!(email: "clean@example.com", password: "password123")
    user.accounts.create!(name: "Checking", kind: :asset, currency: currencies(:usd))

    sign_in_as(user)

    assert_text "Everything's in sync."
    assert_no_text "Get started"
  end

  test "a new user is offered first steps" do
    sign_in_as(User.create!(email: "new@example.com", password: "password123"))

    within(".empty-state") do
      assert_text "Get started"
      assert_link "New account"
      assert_link "Go to Integrations"
    end
    assert_no_selector ".dashboard__net-worth"
  end

  test "the net worth table drops its breakdown only when it would not fit, and never scrolls" do
    user = users(:one)
    user.accounts.create!(name: "Coins", kind: :asset, currency: currencies(:btc)).update_column(:balance_minor, 289_912_845)
    accounts(:liability_account).update_column(:balance_minor, -37_257_344)
    sign_in_as(user)

    page.driver.browser.manage.window.resize_to(600, 900)
    within(".dashboard__net-worth") { assert_text "Liabilities" }
    assert_not net_worth_overflows?

    page.driver.browser.manage.window.resize_to(320, 900)
    within(".dashboard__net-worth") do
      assert_text "BTC"
      assert_no_text "Liabilities"
    end
    assert_not net_worth_overflows?

    # Widening again brings the breakdown back.
    page.driver.browser.manage.window.resize_to(600, 900)
    within(".dashboard__net-worth") { assert_text "Liabilities" }
  ensure
    page.driver.browser.manage.window.resize_to(1400, 1400)
  end

  test "on a phone a recent transaction shows its direction instead of From → To" do
    user = users(:one)
    Transaction.create!(user: user, src_account: accounts(:asset_account), dest_account: accounts(:expense_account),
      description: "Sample Vendor purchase", amount_minor: 1_250, currency: currencies(:usd), transacted_at: Time.current)
    sign_in_as(user)
    page.driver.browser.manage.window.resize_to(390, 900)

    within(".dashboard__recent tr", text: "Sample Vendor purchase") do
      assert_selector ".dashboard__phone-type", text: "Withdrawal"
      assert_selector ".dashboard__currency-code", text: "USD"
      assert_no_text "Asset Account → Expense Account"
      assert_no_selector "td.dashboard__type-column", visible: true
    end
  ensure
    page.driver.browser.manage.window.resize_to(1400, 1400)
  end

  private

    def net_worth_overflows?
      page.evaluate_script(<<~JS)
        (() => {
          const wrapper = document.querySelector(".dashboard__net-worth").parentElement
          return wrapper.scrollWidth > wrapper.clientWidth
        })()
      JS
    end
end
