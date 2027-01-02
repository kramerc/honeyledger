# Keep presets relative in URLs and saved searches. Resolve them once per
# request so every visibility and insertion check uses the same calendar days.
class Transaction::DateFilter
  PRESETS = { "this_month" => "This month", "last_month" => "Last month", "this_year" => "This year" }.freeze
  KEYS = %i[period from_date to_date].freeze

  attr_reader :params, :error

  def initialize(input, today: Date.current)
    @params = KEYS.index_with do |key|
      value = input[key] || input[key.to_s]
      value.presence if value.is_a?(String)
    end.compact

    if params[:period]
      @params = params.slice(:period)
      range = preset_range(today)
      @error = "Choose a valid date preset." unless range
      @first = range&.begin
      @last = range&.end
    else
      @first = parse(params[:from_date])
      @last = parse(params[:to_date])
      @error = "Start date must be on or before end date." if @first && @last && @first > @last
    end
  rescue Date::Error
    @error = "Enter valid dates in YYYY-MM-DD format."
  end

  def apply(scope)
    return scope.none if error
    return scope if params.empty?

    # The next local midnight handles both short and long daylight-saving days.
    scope.where(transacted_at: @first&.in_time_zone...@last&.next_day&.in_time_zone)
  end

  # The calendar days a preset stands for right now. Unlike params, this tells
  # apart two lists showing the same preset before and after it rolled over.
  def resolved_dates
    "#{@first}/#{@last}"
  end

  def label
    return "Invalid dates" if error
    return PRESETS[params[:period]] if params[:period]
    return "#{@first} to #{@last}" if @first && @last
    return "From #{@first}" if @first
    "Through #{@last}" if @last
  end

  private
    def preset_range(today)
      case params[:period]
      when "this_month" then today.all_month
      when "last_month" then today.last_month.all_month
      when "this_year" then today.all_year
      end
    end

    def parse(value)
      return unless value
      raise Date::Error unless value.match?(/\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z/) && !value.start_with?("0000")

      Date.iso8601(value)
    end
end
