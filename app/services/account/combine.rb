# Folds the selected expense and revenue accounts of one party into a single name.
# Each kind is merged on its own, so the party is left with at most one expense and
# one revenue account, unless money_in is "refund": then everything lands in one
# expense account, and money received from the party reduces what was spent.
class Account::Combine
  MONEY_IN = %w[ income refund ].freeze

  attr_reader :errors

  # import_text adds a rule sending new imports whose description contains it to the
  # combined account; nil adds none.
  def initialize(accounts:, name:, user:, money_in: nil, import_text: nil)
    @accounts    = Array(accounts).uniq
    @name        = name.to_s.strip
    @user        = user
    @money_in    = money_in.presence || "income"
    @import_text = import_text&.strip
    @errors      = []
  end

  def call
    validate!
    return false if @errors.any?

    ActiveRecord::Base.transaction do
      targets = groups.map { |kind, accounts| combine(kind, accounts) }
      save_import_rule(targets.first) if @import_text
      raise ActiveRecord::Rollback if @errors.any?
    end

    @errors.none?
  rescue ActiveRecord::RecordInvalid => e
    @errors.concat(e.record.errors.full_messages)
    false
  rescue ActiveRecord::RecordNotUnique
    @errors << "Something else just used that name or import text. Try again."
    false
  end

  private

    def validate!
      @errors << "Select at least two accounts to combine" if @accounts.size < 2
      @errors << "Enter a name" if @name.blank?
      @errors << "Choose what money in counts as" unless MONEY_IN.include?(@money_in)
      @errors << "Enter the text new imports must contain" if @import_text&.empty?
      @errors << "All accounts must belong to you" unless @accounts.all? { |account| account.user_id == @user.id }
      @errors << "All accounts must use the same currency" if @accounts.map(&:currency_id).uniq.size > 1

      unless @accounts.all? { |account| account.income_expense? && account.real? }
        @errors << "Only expense and revenue accounts can be combined"
      end

      # A rule has no direction yet (issue 448), so it can't feed two accounts.
      if @import_text && groups.size > 1
        @errors << "Future imports can only be routed when money in counts as refunds"
      end
    end

    # The kind each resulting account has => the accounts that go into it.
    def groups
      @groups ||= begin
        by_kind = @accounts.group_by(&:kind)
        by_kind.size > 1 && @money_in == "refund" ? { "expense" => @accounts } : by_kind
      end
    end

    def combine(kind, accounts)
      target = account_to_keep(accounts.select { |account| account.kind == kind })
      sources = accounts - [ target ]

      if sources.any?
        merge = Account::Merge.new(target: target, sources: sources, user: @user, revenue_into_expense: true)
        unless merge.call
          @errors.concat(merge.errors)
          raise ActiveRecord::Rollback
        end
      end

      rename(target)
      target
    end

    # Renaming comes after the merge, so a name freed by a merged account can be reused.
    def rename(target)
      if @user.accounts.where(kind: target.kind).where.not(id: target.id).exists?([ "LOWER(name) = LOWER(?)", @name ])
        @errors << "Another #{target.kind} account is already named “#{@name}”. Select it too, or choose a different name."
        raise ActiveRecord::Rollback
      end

      target.update!(name: @name)
    end

    # The account already carrying the name, else the busiest, else the oldest.
    def account_to_keep(accounts)
      accounts.find { |account| account.name.casecmp?(@name) } ||
        accounts.min_by { |account| [ -transaction_counts.fetch(account.id, 0), account.id ] }
    end

    # Every selected account's count, read once, before anything moves.
    def transaction_counts
      @transaction_counts ||= %i[ src_account_id dest_account_id ]
        .map { |side| Transaction.where(side => @accounts.map(&:id)).group(side).count }
        .reduce { |sources, destinations| sources.merge(destinations) { |_, *counts| counts.sum } }
    end

    def save_import_rule(target)
      existing = @user.import_rules.contains.find_by("LOWER(match_pattern) = LOWER(?)", @import_text)
      return @user.import_rules.create!(match_type: :contains, match_pattern: @import_text, account: target) if existing.nil?
      # Merging has already moved the selected accounts' rules to the target.
      return if existing.account_id == target.id && !existing.exclude?

      @errors << "An import rule for “#{@import_text}” already exists. Edit it under Import Rules, or use different text."
      raise ActiveRecord::Rollback
    end
end
