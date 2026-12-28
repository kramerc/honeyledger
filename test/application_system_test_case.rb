require "test_helper"

# Capybara 3.40 (the latest release) ends each Chrome session reset with the
# DevTools call Storage.clearDataForOrigin(origin: "*"). Chrome 158 rejects
# "*" as an invalid URL, so every system test errored in teardown. Clear the
# app server's own origin instead, which is the only one the tests visit.
# Drop this once Capybara stops sending the wildcard.
module ChromeStorageClearForAppOrigin
  private

  def execute_cdp(cmd, params = {})
    if cmd == "Storage.clearDataForOrigin" && params[:origin] == "*"
      origin = Capybara.current_session.server&.base_url
      return if origin.nil?

      params = params.merge(origin: origin)
    end
    super
  end
end
Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeStorageClearForAppOrigin)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  if ENV["CAPYBARA_SERVER_PORT"]
    served_by host: "rails-app", port: ENV["CAPYBARA_SERVER_PORT"]

    driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 1400 ], options: {
      browser: :remote,
      url: "http://#{ENV["SELENIUM_HOST"]}:4444"
    }
  else
    driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 1400 ]
  end

  # The remote-Selenium setup pins the app server port; give each parallel
  # worker (see test_helper.rb) its own.
  parallelize_setup do |worker|
    Capybara.server_port = ENV["CAPYBARA_SERVER_PORT"].to_i + worker if ENV["CAPYBARA_SERVER_PORT"]
  end

  # Runs after a failure's screenshot is taken, so that still shows the
  # viewport the test used.
  teardown { reset_viewport }

  # Gives the page a viewport of exactly this size until reset_viewport or the
  # end of the test. Resizing the window can't do that everywhere: Chrome on
  # macOS never makes one narrower than 500px and doesn't say so, which leaves
  # a phone test running at the wrong width.
  def resize_viewport(width, height)
    @viewport_resized = true
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: height, deviceScaleFactor: 1, mobile: false)
    assert_equal width, page.evaluate_script("window.innerWidth"), "the viewport did not take the requested width"
  end

  def reset_viewport
    return unless @viewport_resized

    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    @viewport_resized = false
  end

  # Chooses an account in a transaction form's From or To field the way a user
  # does: open it, type the name, click the match.
  def pick_account(name, from:)
    field = find_field(from, exact: true)
    field.click
    field.send_keys(name)
    find("[role=option]", text: name, exact_text: true).click
    assert_field from, with: name, exact: true
  end

  # Signs in by handing the browser the session cookie the login form would
  # have set, skipping the form round trip that most tests don't exercise.
  # Shares its name with the cookie-based SessionTestHelper#sign_in_as used by
  # integration tests, so a test reads the same way regardless of its base
  # class. Visits the home page, which sends a signed-in user to the dashboard,
  # so a test can click navigation straight away.
  def sign_in_as(user)
    session = user.sessions.create!

    # Selenium only sets cookies for the page's current origin, so load the
    # cheapest page the app serves first.
    visit rails_health_check_path
    page.driver.browser.manage.add_cookie(
      name: "session_id", value: SessionTestHelper.signed_session_cookie(session),
      path: "/", http_only: true, same_site: "Lax"
    )

    visit root_path
    assert_link "Logout"
  end

  # Logs in through the real form, for tests of the login flow itself. Every
  # user fixture carries the "password123" digest.
  def sign_in_through_form(user)
    visit new_session_path
    fill_in "Email", with: user.email
    fill_in "Password", with: "password123"
    click_button "Log in"
    assert_link "Logout"
  end
end
