class Account < ApplicationRecord
  RESERVED_NAMES = [ "Opening Balance" ].freeze
  # Expense and revenue accounts are categories rather than places money sits,
  # and imports create one per merchant, so the sidebar lists only these kinds.
  SIDEBAR_KINDS = %w[ asset liability equity ].freeze

  belongs_to :user
  belongs_to :currency, optional: true

  attribute :balance_minor, MinorUnitsType.new

  # Initialize the balance except for virtual accounts, as those don't have balances.
  before_create -> { self.balance_minor = self.balance_minor.to_i }, unless: :virtual?

  # Transactions (source, destination, opening balance)
  before_destroy -> { opening_balance_transaction.destroy! }, if: -> { opening_balance_transaction.present? && empty? }
  has_many :src_transactions, class_name: "Transaction", foreign_key: "src_account_id", dependent: :restrict_with_error
  has_many :dest_transactions, class_name: "Transaction", foreign_key: "dest_account_id", dependent: :restrict_with_error
  before_validation :assign_opening_balance_transaction_attributes, if: :opening_balance_callback_needed?
  validate :opening_balance_not_allowed_for_kind, if: :opening_balance_callback_needed?
  validate :opening_balance_transaction_is_valid, if: :opening_balance_callback_needed?
  after_save :save_or_destroy_opening_balance_transaction, if: :opening_balance_callback_needed?

  has_many :import_rules, dependent: :destroy
  has_many :account_sources, dependent: :destroy
  has_many :csv_imports, class_name: "Csv::Import", dependent: :destroy

  after_create_commit  :broadcast_sidebar_insert, if: :in_sidebar?
  after_update_commit  :broadcast_sidebar_change, if: :real?
  after_destroy_commit :broadcast_sidebar_remove, if: :in_sidebar?

  enum :kind, %i[ asset liability equity expense revenue ]

  validates :currency, presence: true, unless: :virtual?
  validates :kind, presence: true
  validates :name, presence: true
  validates :name, uniqueness: { scope: [ :user_id, :kind ], case_sensitive: false }
  validate :name_not_reserved, unless: :virtual?
  validate :currency_matches_wallet_sources, if: :currency_id_changed?, on: :update

  scope :real, -> { where(virtual: false) }
  scope :virtual, -> { where(virtual: true) }
  scope :in_sidebar, -> { real.where(kind: SIDEBAR_KINDS) }
  scope :linkable, -> { where(kind: %i[ asset liability ]) }
  scope :unlinked, -> { where.missing(:account_sources) }

  # A linked aggregator account's own balance beside the ledger's, for the
  # account summary header. balance_minor and difference_minor (ledger minus
  # reported) are in this account's minor units, and nil when the source
  # reports in another currency, since the two amounts would not compare.
  ReportedBalance = Data.define(:sourceable, :balance_minor, :as_of, :difference_minor) do
    def comparable?
      !balance_minor.nil?
    end
  end

  # Broadcasts the sidebar link and the summary header of each real account in
  # ids, after something changed their balances.
  def self.broadcast_balances(ids)
    real.where(id: ids).includes(:currency).find_each do |account|
      account.broadcast_sidebar_update
      account.broadcast_summary_update
    end
  end

  def self.find_or_create_for_import(user:, description:, kind:, currency:, skip_rules: false)
    unless skip_rules
      rule = user.import_rules.for_description(description).first
      return rule.account if rule
    end

    scope = user.accounts.where(kind: kind).where("LOWER(name) = LOWER(?)", description)
    existing = scope.first
    return existing if existing

    user.accounts.create!(name: description, kind: kind, currency: currency)
  rescue ActiveRecord::RecordNotUnique
    scope.first || raise
  rescue ActiveRecord::RecordInvalid => e
    raise unless e.record.errors.of_kind?(:name, :taken)
    scope.first || raise
  end

  # The other side of an imported row that no import rule routes to an expense or
  # revenue account. Money going out is spending. Money coming in from a party you
  # have spent with is usually a refund, so it goes back to that party's expense
  # account when one exists, even beside a revenue account of the same name (#351).
  #
  # An expense account in another currency is passed over: the row's amount is in
  # the ledger account's currency and would be taken off the balance in the wrong
  # unit. Pass refundable: false when the description doesn't identify a party.
  def self.counterpart_for_import(user:, description:, ledger_side:, currency:, refundable: true)
    if ledger_side == :dest && refundable
      refunded = user.accounts.real.expense.where(currency: currency).find_by("LOWER(name) = LOWER(?)", description)
      return refunded if refunded
    end

    kind = ledger_side == :src ? :expense : :revenue
    find_or_create_for_import(user: user, description: description, kind: kind, currency: currency, skip_rules: true)
  end

  def self.opening_balance_for(user:, kind:)
    scope = Account.where(user: user, kind: kind, virtual: true)
                   .where("LOWER(name) = LOWER(?)", "Opening Balance")
    existing = scope.first
    return existing if existing

    Account.create!(user: user, kind: kind, name: "Opening Balance", virtual: true)
  rescue ActiveRecord::RecordNotUnique
    scope.first || raise
  rescue ActiveRecord::RecordInvalid => e
    raise unless e.record.errors.of_kind?(:name, :taken)
    scope.first || raise
  end

  # Money spent with and money earned from one party sit in two accounts of the
  # same name. Returns this party's account of the given kind, unsaved when it
  # has none yet. The name is unique per kind whatever the currency, so the
  # result may be in another currency than this account.
  def counterpart_of_kind(kind)
    return self if persisted? && self.kind == kind.to_s

    user.accounts.real.where(kind: kind).find_by("LOWER(name) = LOWER(?)", name) ||
      Account.new(user: user, name: name, kind: kind, currency: currency)
  end

  def income_expense?
    expense? || revenue?
  end

  def balance_sheet?
    asset? || liability? || equity?
  end

  # Only asset and liability accounts can be backed by an aggregator source; the
  # `linkable` scope is the collection-level counterpart.
  def linkable?
    asset? || liability?
  end

  def build_opening_balance_transaction(transaction_attributes = {})
    @opening_balance_transaction = Transaction.new({
      user: user,
      currency: currency,
      opening_balance: true
    }.merge(transaction_attributes))
  end

  def opening_balance_transaction
    @opening_balance_transaction ||= Transaction.where(src_account: self)
      .or(Transaction.where(dest_account: self))
      .opening_balances
      .first
  end

  # Virtual attributes for the opening balance form fields.
  # Reading derives the signed amount from the persisted transaction so the form pre-fills correctly.
  attr_writer :opening_balance_amount, :opening_balance_transacted_at

  def opening_balance_amount
    return @opening_balance_amount if instance_variable_defined?(:@opening_balance_amount)
    return nil unless opening_balance_transaction
    t = opening_balance_transaction
    t.src_account&.real? ? -t.amount : t.amount
  end

  def opening_balance_transacted_at
    return @opening_balance_transacted_at if instance_variable_defined?(:@opening_balance_transacted_at)
    opening_balance_transaction&.transacted_at
  end

  def reset_balance
    return false if virtual?

    deposits = Transaction.unexcluded.where(dest_account: self).sum(:amount_minor)
    withdrawals = Transaction.unexcluded.where(src_account: self).sum("COALESCE(fx_amount_minor, amount_minor)")
    update_column(:balance_minor, deposits - withdrawals)
  end

  def empty?
    count = Transaction.where(src_account: self).or(Transaction.where(dest_account: self)).count
    count -= 1 if opening_balance_transaction.present?
    count.zero?
  end

  def real?
    !virtual?
  end

  # Returns the opening balance amount in minor units with the correct sign for display.
  # Since opening balance transactions always store a positive amount_minor, the direction
  # is re-derived from whether the real account is the source (negative) or destination (positive).
  def opening_balance_amount_minor
    return nil unless opening_balance_transaction
    t = opening_balance_transaction
    t.src_account&.real? ? -t.amount_minor.to_i : t.amount_minor
  end

  # Check if a user has access to this account
  # Currently checks ownership, but can be extended for sharing
  def accessible_by?(user)
    user_id == user.id
  end

  def self.sidebar_kind_target_id(kind)
    "sidebar_accounts_#{kind}"
  end

  def in_sidebar?
    real? && kind.in?(SIDEBAR_KINDS)
  end

  def broadcast_sidebar_update
    return unless in_sidebar?

    broadcast_update_to(
      user, :sidebar,
      target: [ self, :sidebar_link ],
      partial: "accounts/sidebar_link_content",
      locals: { account: self }
    )
  end

  # Each linked source's reported balance. Ledger balances are deposits minus
  # withdrawals and the aggregators sign theirs the same way (an owed card
  # balance is negative on both), so they compare as-is, but only when the
  # source reports in this account's currency: a SimpleFIN or Lunch Flow account
  # may report another one. Sources that report no balance are left out.
  #
  # as_of is when the source last reported that balance: SimpleFIN's own
  # balance date, otherwise when the balance last changed. Never the
  # connection's refreshed_at, which also advances on a failed refresh.
  def reported_balances
    return [] if virtual? || currency.nil?

    account_sources.includes(:sourceable).filter_map do |account_source|
      sourceable = account_source.sourceable
      next if sourceable.nil? || sourceable.balance.blank?

      as_of = sourceable.respond_to?(:balance_date) ? sourceable.balance_date : sourceable.balance_changed_at
      if sourceable.currency.to_s.casecmp?(currency.code)
        reported_minor = Minorable::Helpers.minor_from(sourceable.balance, currency.decimal_places)
        ReportedBalance.new(sourceable: sourceable, balance_minor: reported_minor, as_of: as_of,
                            difference_minor: balance_minor.to_i - reported_minor)
      else
        ReportedBalance.new(sourceable: sourceable, balance_minor: nil, as_of: as_of, difference_minor: nil)
      end
    end
  end

  # Linked sources that mirror brokerage positions, for the account summary
  # header's positions tables.
  def sources_with_positions
    return [] if virtual?

    account_sources.includes(:sourceable).filter_map(&:sourceable).select { |sourceable| sourceable.positions.any? }
  end

  def broadcast_summary_update
    return if virtual?

    broadcast_replace_to(
      self, :summary,
      target: [ self, :summary ],
      partial: "accounts/summary",
      locals: { account: self }
    )
  end

  def broadcast_sidebar_insert
    broadcast_append_to(
      user, :sidebar,
      target: self.class.sidebar_kind_target_id(kind),
      partial: "accounts/sidebar_item",
      locals: { account: self }
    )
  end

  def broadcast_sidebar_remove
    broadcast_remove_to(user, :sidebar, target: [ self, :sidebar_item ])
  end

  private

    def broadcast_sidebar_change
      if saved_change_to_kind?
        broadcast_sidebar_remove if kind_before_last_save.in?(SIDEBAR_KINDS)
        broadcast_sidebar_insert if in_sidebar?
      elsif saved_change_to_name?
        broadcast_sidebar_update
      end
      broadcast_summary_update if saved_change_to_name? || saved_change_to_kind? || saved_change_to_currency_id?
    end

    def name_not_reserved
      if RESERVED_NAMES.any? { |reserved| name&.casecmp?(reserved) }
        errors.add(:name, "is reserved")
      end
    end

    def opening_balance_not_allowed_for_kind
      # Only block when the user is actively supplying an amount — existing
      # transactions on unusual accounts (bug data) should not prevent saving.
      return unless expense? || revenue?
      return unless instance_variable_defined?(:@opening_balance_amount) && @opening_balance_amount.present?

      errors.add(:opening_balance_amount, "is not allowed for #{kind} accounts")
    end

    def opening_balance_callback_needed?
      # Always run if there is already an opening balance transaction to maintain.
      return true if opening_balance_transaction.present?

      # Otherwise only run if a meaningful (non-blank, non-zero) amount is provided.
      return false unless instance_variable_defined?(:@opening_balance_amount)

      raw_amount = @opening_balance_amount
      return false if raw_amount.blank?

      amount_decimal = begin
        BigDecimal(raw_amount)
      rescue ArgumentError, TypeError
        # Unparseable input (e.g. "hello"): let validations handle it.
        return true
      end

      !amount_decimal.zero?
    end

    def assign_opening_balance_transaction_attributes
      t = opening_balance_transaction || build_opening_balance_transaction
      t.user = user
      t.currency = currency
      t.opening_balance = true

      # Set transacted_at first so it's present even when we return early for blank/zero amounts
      t.transacted_at = @opening_balance_transacted_at if instance_variable_defined?(:@opening_balance_transacted_at)

      if instance_variable_defined?(:@opening_balance_amount)
        t.amount = @opening_balance_amount
        amount_decimal = begin; BigDecimal(@opening_balance_amount); rescue ArgumentError, TypeError; nil; end
        # Blank/zero: transaction will be destroyed in after_save; skip account assignment
        return if @opening_balance_amount.blank? || (amount_decimal && amount_decimal.zero?)
        if amount_decimal.nil?
          # Unparseable (e.g. "hello"): leave raw amount so Minorable validates it
          # Determine direction from existing account roles (or default to positive if new)
          negative = t.src_account_id == id
        else
          negative = amount_decimal.negative?
          t.amount = amount_decimal.abs
        end
      else
        # Derive direction from the existing account roles. Amount_minor is now
        # always stored as a positive value so its sign cannot be used.
        negative = t.src_account_id == id
        t.amount_minor = t.amount_minor.to_i.abs
        return if t.amount_minor.zero?
      end

      t.cleared_at = t.transacted_at

      if negative
        t.src_account = self
        t.dest_account = Account.opening_balance_for(user: user, kind: :expense)
      else
        t.src_account = Account.opening_balance_for(user: user, kind: :revenue)
        t.dest_account = self
      end
    end

    def opening_balance_transaction_is_valid
      unless opening_balance_transaction.valid?
        opening_balance_transaction.errors.each do |error|
          account_attribute = case error.attribute
          when :amount, :amount_minor then :opening_balance_amount
          when :transacted_at then :opening_balance_transacted_at
          else :"opening_balance_transaction.#{error.attribute}"
          end

          errors.add(account_attribute, error.message)
        end
      end
    end

    def save_or_destroy_opening_balance_transaction
      should_destroy = if opening_balance_transaction.amount_written?
        opening_balance_transaction.amount.to_d.zero?
      else
        opening_balance_transaction.amount_minor.to_i.zero?
      end

      if should_destroy
        opening_balance_transaction.destroy! if opening_balance_transaction.persisted?
        @opening_balance_transaction = nil
      else
        opening_balance_transaction.save!
      end
    end

    # A linked wallet's amounts are in its coin's minor units; switching the
    # ledger account to another currency would reinterpret them (satoshis as cents).
    def currency_matches_wallet_sources
      wallet_currencies = account_sources.where(sourceable_type: "Blockchain::Account").includes(:sourceable).map { |source| source.sourceable.currency }
      return if wallet_currencies.all? { |code| code == currency&.code }

      errors.add(:currency, "must stay #{wallet_currencies.uniq.to_sentence} while a wallet is linked")
    end
end
