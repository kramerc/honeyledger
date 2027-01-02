require "test_helper"

class Transaction::DateFilterTest < ActiveSupport::TestCase
  setup do
    @scope = users(:one).transactions.where(id: [ transactions(:one), transactions(:two) ])
    @first = transactions(:one)
    @last = transactions(:two)
  end

  test "relative periods cross the year boundary and stay relative when reused" do
    @first.update_column(:transacted_at, Time.zone.local(2025, 12, 31, 23, 59))
    @last.update_column(:transacted_at, Time.zone.local(2026, 1, 1))
    today = Date.new(2026, 1, 10)
    previous = Transaction::DateFilter.new({ period: "last_month", from_date: "2026-01-01" }, today:)
    assert_equal({ period: "last_month" }, previous.params)
    assert_equal "Last month", previous.label
    assert_equal "2025-12-01/2025-12-31", previous.resolved_dates
    assert_equal "2026-01-01/2026-01-31", Transaction::DateFilter.new(previous.params, today: today.next_month).resolved_dates
    assert_equal [ @first ], previous.apply(@scope)
    assert_equal [ @last ], Transaction::DateFilter.new(previous.params.stringify_keys, today: today.next_month).apply(@scope)
    assert_equal [ @last ], Transaction::DateFilter.new({ period: "this_month" }, today:).apply(@scope)
    assert_equal [ @last ], Transaction::DateFilter.new({ period: "this_year" }, today: today.next_month).apply(@scope)
  end

  test "a single local day starts at midnight and ends before the next midnight even across DST" do
    Time.use_zone("America/Los_Angeles") do
      [ Date.new(2026, 3, 8), Date.new(2026, 11, 1) ].each do |day|
        filter = Transaction::DateFilter.new({ from_date: day.iso8601, to_date: day.iso8601 })
        assert_equal "#{day} to #{day}", filter.label
        @first.update_column(:transacted_at, day.in_time_zone)
        @last.update_column(:transacted_at, day.next_day.in_time_zone - 1.second)
        assert_equal 2, filter.apply(@scope).count
        @first.update_column(:transacted_at, day.in_time_zone - 1.second)
        @last.update_column(:transacted_at, day.next_day.in_time_zone)
        assert_empty filter.apply(@scope)
      end
    end
  end

  test "either end can be left open and blank dates leave the scope alone" do
    @first.update_column(:transacted_at, Time.zone.local(2026, 1, 1))
    @last.update_column(:transacted_at, Time.zone.local(2026, 1, 2))
    lower = Transaction::DateFilter.new({ from_date: "2026-01-02" })
    upper = Transaction::DateFilter.new({ to_date: "2026-01-01" })
    assert_equal "From 2026-01-02", lower.label
    assert_equal "Through 2026-01-01", upper.label
    assert_equal [ @last ], lower.apply(@scope)
    assert_equal [ @first ], upper.apply(@scope)
    blank = Transaction::DateFilter.new({ period: "", from_date: "", to_date: [] })
    assert_nil blank.label
    assert_same @scope, blank.apply(@scope)
  end

  test "invalid dates, unknown periods and reversed ranges never broaden the search" do
    [ { period: "unknown" }, { from_date: "2026-02-29" }, { to_date: "20261231" },
      { from_date: "2026-03-02", to_date: "2026-03-01" } ].each do |input|
      filter = Transaction::DateFilter.new(input)
      assert_predicate filter.error, :present?
      assert_equal "Invalid dates", filter.label
      assert_empty filter.apply(@scope)
    end
  end
end
