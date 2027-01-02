class Transaction::AttributeFilter
  BALANCE_SHEET = %w[asset liability equity].freeze
  # Use the same account pairs for the displayed type and its SQL predicate.
  TYPES = {
    "withdrawal" => [ BALANCE_SHEET, %w[expense] ],
    "refund" => [ %w[expense], BALANCE_SHEET ],
    "deposit" => [ %w[revenue], BALANCE_SHEET ],
    "clawback" => [ BALANCE_SHEET, %w[revenue] ],
    "transfer" => [ BALANCE_SHEET, BALANCE_SHEET ]
  }.freeze
  LABELS = {
    "withdrawal" => "↓ Withdrawal", "refund" => "↑ Refund", "deposit" => "↑ Deposit",
    "clawback" => "↓ Clawback", "transfer" => "⇄ Transfer"
  }.freeze
  STATUSES = { "cleared" => "Cleared", "uncleared" => "Uncleared" }.freeze
  SOURCES = {
    "manual" => "Manual", "simplefin" => "SimpleFIN", "lunchflow" => "Lunch Flow",
    "blockchain" => "On-chain", "csv" => "CSV"
  }.freeze

  def self.type_for(transaction)
    TYPES.each do |type, (from, to)|
      return type if from.include?(transaction.src_account.kind) && to.include?(transaction.dest_account.kind)
    end
    "transfer"
  end

  attr_reader :params, :error

  def initialize(input)
    @params = {}
    { transaction_type: TYPES, cleared_status: STATUSES }.each do |name, choices|
      value = input[name]
      next if value.nil? || value == ""

      @params[name] = choices.key?(value) ? value : invalid
    end
    requested = Array.wrap(input[:sources])
    sources = SOURCES.keys & requested
    sources << invalid if (requested - sources).any?
    @params[:sources] = sources if sources.any?
  end

  def apply(scope, user:)
    return scope.none if error

    if (type = params[:transaction_type])
      from, to = TYPES.fetch(type)
      matches = scope.where(src_account_id: user.accounts.where(kind: from), dest_account_id: user.accounts.where(kind: to))
      # Changing an account kind can leave two counterpart sides on an
      # existing row. The type indicator falls back to Transfer for these too.
      if type == "transfer"
        counterparts = user.accounts.where.not(kind: BALANCE_SHEET)
        matches = matches.or(scope.where(src_account_id: counterparts, dest_account_id: counterparts))
      end
      scope = matches
    end

    case params[:cleared_status]
    when "cleared" then scope = scope.where.not(cleared_at: nil)
    when "uncleared" then scope = scope.where(cleared_at: nil)
    end

    return scope unless (sources = params[:sources])

    types = (sources - [ "manual" ]).map { |source| "#{source.camelize}::Transaction" }
    matches = scope.where(id: Transaction::Search.sourced_ids(user, TransactionSource.where(sourceable_type: types)))
    return matches unless sources.include?("manual")

    manual = scope.where.not(id: Transaction::Search.sourced_ids(user, TransactionSource.all))
    types.empty? ? manual : manual.or(matches)
  end

  private
    # Keep malformed filters removable across searches without echoing input.
    def invalid
      @error = "Choose a valid transaction type, cleared status and source."
      "invalid"
    end
end
