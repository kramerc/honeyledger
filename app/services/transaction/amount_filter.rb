class Transaction::AmountFilter
  KEYS = %i[exact_amount min_amount max_amount currency].freeze

  attr_reader :params, :errors

  def initialize(input)
    @errors = {}
    @params = KEYS.index_with do |key|
      value = input[key] || input[key.to_s]
      next unless value.is_a?(String)

      value.include?("\0") ? value : value.strip.presence
    end.compact

    if params[:currency] && (params[:currency].include?("\0") || !Currency.exists?(code: params[:currency]))
      errors[:currency] = [ "Choose a valid currency." ]
    end

    @amounts = params.except(:currency).transform_values { |value| decimal(value) }
    if @amounts.value?(nil)
      errors[:amount] = [ "Enter amounts as non-negative decimals, such as 12.50." ]
    elsif params[:exact_amount] && @amounts.size > 1
      errors[:amount] = [ "Choose either an exact amount or a range." ]
    elsif params[:min_amount] && params[:max_amount] && @amounts[:min_amount] > @amounts[:max_amount]
      errors[:amount] = [ "Minimum amount must be at most the maximum amount." ]
    end
  end

  def apply(scope)
    return scope.none if errors.any?
    return scope if params.empty?

    scope = scope.joins(:currency)
    scope = scope.where(currencies: { code: params[:currency] }) if params[:currency]

    # Scale the input without rounding it to a whole minor unit. A bound
    # between cents stays between cents, and an exact match there is impossible.
    scale = "POWER(10::numeric, currencies.decimal_places)"
    scope = scope.where("ABS(transactions.amount_minor) = ?::numeric * #{scale}", @amounts[:exact_amount]) if @amounts[:exact_amount]
    scope = scope.where("ABS(transactions.amount_minor) >= ?::numeric * #{scale}", @amounts[:min_amount]) if @amounts[:min_amount]
    scope = scope.where("ABS(transactions.amount_minor) <= ?::numeric * #{scale}", @amounts[:max_amount]) if @amounts[:max_amount]
    scope
  end

  def label
    return "Invalid amount" if errors[:amount]
    return "Amount #{params[:exact_amount]}" if params[:exact_amount]
    return "Amount #{params[:min_amount]} to #{params[:max_amount]}" if params[:min_amount] && params[:max_amount]
    return "At least #{params[:min_amount]}" if params[:min_amount]
    "At most #{params[:max_amount]}" if params[:max_amount]
  end

  private
    # Accept the ledger's own grouping and unit prefix. A symbol can stand
    # for several currencies, so only the currency selector restricts rows.
    def decimal(value)
      unless value.start_with?(/[0-9.]/)
        @symbols ||= Currency.distinct.pluck(:symbol).sort_by(&:length).reverse
        symbol = @symbols.find { |unit| value.start_with?(unit) }
        value = value.delete_prefix(symbol) if symbol
      end

      return unless value.match?(/\A(?:(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]+)?|\.[0-9]+)\z/)

      BigDecimal(value.delete(","))
    end
end
