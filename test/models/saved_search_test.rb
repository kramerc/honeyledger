require "test_helper"

class SavedSearchTest < ActiveSupport::TestCase
  test "the name and criteria are filtered from logs" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter("saved_search" => { "name" => "Private" }, "criteria" => { "q" => "Private" },
      "account" => { "name" => "Visible" })

    assert_equal "[FILTERED]", filtered["saved_search"]["name"]
    assert_equal "[FILTERED]", filtered["criteria"]
    assert_equal "Visible", filtered["account"]["name"]
  end
end
