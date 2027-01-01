require "application_system_test_case"
require_relative "../test_helpers/demo_data_test_helper"

class DemoDataSystemTest < ApplicationSystemTestCase
  include DemoDataTestHelper

  test "the login page is prefilled with the demo login in development" do
    seed_demo_data

    Rails.stub(:env, "development".inquiry) do
      visit new_session_path
      assert_field "Email", with: DemoData::EMAIL
      assert_field "Password", with: DemoData::PASSWORD
      click_button "Log in"
      assert_current_path dashboard_path
    end
  end

  test "the demo user logs in and sees positions on the brokerage account page" do
    user = seed_demo_data
    sign_in_through_form(user)
    visit account_transactions_path(user.accounts.find_by!(name: "Example Brokerage"))

    assert_selector "h1", text: "Example Brokerage"
    within(".positions") do
      assert_text "$2,693.58 cash, $28,620.22 investments"
      assert_selector "tbody tr", count: 4
      assert_text "Sample Total Market Index Fund"
      assert_selector ".positions__gain--negative", text: "$228.00"
    end
  end
end
