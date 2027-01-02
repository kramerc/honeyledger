class Transaction::AmountFilter
  KEYS = %i[exact_amount min_amount max_amount currency].freeze

  attr_reader :params, :errors

  def initialize(input)
    @errors = {}
    @params = KEYS.index_with do |key|
      value = input[key] || input[key.to_s]
      value.strip.presence if value.is_a?(String)
    end.compact

    if params[:currency] && !Currency.exists?(code: params[:currency])
      errors[:currency] = [ "Choose a valid currency." ]
    end

    amounts = params.except(:currency)
    if amounts.values.any? { |value| !value.match?(/\A(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)\z/) }
      errors[:amount] = [ "Enter amounts as non-negative decimals, such as 12.50." ]
    elsif params[:exact_amount] && amounts.size > 1
      errors[:amount] = [ "Choose either an exact amount or a range." ]
    elsif params[:min_amount] && params[:max_amount] && BigDecimal(params[:min_amount]) > BigDecimal(params[:max_amount])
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
    scope = scope.where("ABS(transactions.amount_minor) = ?::numeric * #{scale}", params[:exact_amount]) if params[:exact_amount]
    scope = scope.where("ABS(transactions.amount_minor) >= ?::numeric * #{scale}", params[:min_amount]) if params[:min_amount]
    scope = scope.where("ABS(transactions.amount_minor) <= ?::numeric * #{scale}", params[:max_amount]) if params[:max_amount]
    scope
  end

  def label
    return "Invalid amount" if errors[:amount]
    return "Amount #{params[:exact_amount]}" if params[:exact_amount]
    return "Amount #{params[:min_amount]} to #{params[:max_amount]}" if params[:min_amount] && params[:max_amount]
    return "At least #{params[:min_amount]}" if params[:min_amount]
    "At most #{params[:max_amount]}" if params[:max_amount]
  end
end
