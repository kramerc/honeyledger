require "test_helper"

class SavedSearchTest < ActiveSupport::TestCase
  test "the search name and criteria are filtered from request logs" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter("saved_search" => { "search_name" => "Private" }, "criteria" => { "q" => "Private" },
      "exact_amount" => "100", "min_amount" => "1", "max_amount" => "200", "account" => { "name" => "Visible" })

    %w[exact_amount min_amount max_amount].each { |key| assert_equal "[FILTERED]", filtered[key] }

    assert_equal "[FILTERED]", filtered["saved_search"]["search_name"]
    assert_equal "[FILTERED]", filtered["criteria"]
    assert_equal "Visible", filtered["account"]["name"]
  end

  test "the search name and criteria are filtered from SQL logs and inspect" do
    log = StringIO.new
    original_logger = ActiveRecord::Base.logger
    ActiveRecord::Base.logger = ActiveSupport::Logger.new(log, level: Logger::DEBUG)
    search = users(:one).saved_searches.create!(search_name: "Private original", criteria: { q: "Private query" })
    search.update!(search_name: "Private renamed")

    assert_match(/INSERT INTO "saved_searches".*\[FILTERED\]/, log.string)
    assert_match(/UPDATE "saved_searches".*\[FILTERED\]/, log.string)
    assert_no_match(/Private/, log.string)
    assert_includes search.inspect, "search_name: [FILTERED]"
    assert_no_match(/Private/, search.inspect)
  ensure
    ActiveRecord::Base.logger = original_logger
  end
end
