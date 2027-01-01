require "test_helper"
require_relative "../test_helpers/demo_data_test_helper"

class SessionsHelperTest < ActionView::TestCase
  include DemoDataTestHelper

  test "the login form starts with the demo login in development once seeded" do
    seed_demo_data

    assert_equal({ email: DemoData::EMAIL, password: DemoData::PASSWORD }, development_defaults)
  end

  test "the login form starts blank in development without demo data" do
    assert_empty development_defaults
  end

  test "the login form starts blank when someone signed up with the demo email" do
    User.create!(email: DemoData::EMAIL, password: "their own password")

    assert_empty development_defaults
  end

  test "an email in the URL is kept and gets no password" do
    seed_demo_data
    params[:email] = "someone@example.com"

    assert_equal({ email: "someone@example.com" }, development_defaults)
  end

  test "the demo login is never offered outside development" do
    seed_demo_data

    %w[test production].each do |environment|
      Rails.stub(:env, environment.inquiry) { assert_empty login_form_defaults.compact }
    end
  end

  private

  def development_defaults
    Rails.stub(:env, "development".inquiry) { login_form_defaults }
  end
end
