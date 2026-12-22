module AggregatorLinkable
  extend ActiveSupport::Concern

  included do
    has_many :account_sources, as: :sourceable, dependent: :destroy
    has_many :ledger_accounts, class_name: "Account", through: :account_sources, source: :account
    belongs_to :connection

    # The account summary header shows this balance beside the ledger's, in
    # its currency and dated by SimpleFIN's balance_date where there is one.
    after_update_commit :broadcast_ledger_summaries, if: :reported_balance_changed?

    AggregatorLinkable.register(self)
  end

  # Singular accessor for callers that pre-date the M:M move. Aggregator accounts
  # are still single-linked at the controller level, so this is unambiguous in
  # practice; multi-link UI lands in a follow-up.
  def ledger_account
    ledger_accounts.first
  end

  # Use `any?` so callers that preloaded `:ledger_accounts` (e.g. the
  # integrations page) hit the loaded collection instead of issuing a
  # SELECT 1 per aggregator account.
  def linked?
    ledger_accounts.any?
  end

  def unlinked?
    !linked?
  end

  def reported_balance_changed?
    saved_change_to_balance? || saved_change_to_currency? ||
      (has_attribute?(:balance_date) && saved_change_to_balance_date?)
  end

  # While hold_summary_broadcasts runs, only notes that a broadcast is due.
  def broadcast_ledger_summaries
    return @summary_broadcast_due = true if @holding_summary_broadcasts

    ledger_accounts.each(&:broadcast_summary_update)
  end

  # Sends the broadcasts due during the block as one, after it. A refresh saves
  # the balance and the holdings separately, and a header drawn in between
  # would split the new balance using the old holdings. Sent even when the
  # block raises, since whatever was saved by then still shows.
  def hold_summary_broadcasts
    @holding_summary_broadcasts = true
    yield
  ensure
    @holding_summary_broadcasts = false
    if @summary_broadcast_due
      @summary_broadcast_due = false
      broadcast_ledger_summaries
    end
  end

  # Brokerage positions and the cash/investments split of the reported balance,
  # for the account summary header. Overridden by HoldsPositions; a source
  # that mirrors no holdings has neither.
  def positions
    []
  end

  def cash_split
    nil
  end

  # The name an imported ledger account starts with on the new-account form.
  def suggested_ledger_account_name
    name
  end

  class_methods do
    def transaction_class
      "#{name.deconstantize}::Transaction".constantize
    end
  end

  class << self
    # A bank aggregator connection's accounts as the integrations page lists
    # them: linked ones always, unlinked ones only while the last refresh still
    # reported them, so an account the bank dropped stops cluttering the page.
    def visible_accounts(connection)
      return [] if connection.nil?

      threshold = connection.refreshed_at
      connection.accounts.includes(:ledger_accounts).select do |aggregator_account|
        aggregator_account.linked? || aggregator_account.current?(threshold)
      end.sort_by do |aggregator_account|
        [ aggregator_account.institution_name.to_s.downcase, aggregator_account.name.to_s.downcase ]
      end
    end

    # Store class names (stable strings) rather than class objects so the registry
    # stays correct across Zeitwerk reloads. After a reload, redefined classes
    # become new objects; if we held the old objects we'd either leak them or
    # generate stale references in queries. Resolving via `constantize` on each
    # read always returns the current class.
    def register(klass)
      registry_names << klass.name unless registry_names.include?(klass.name)
    end

    def registry
      registry_names.map(&:constantize)
    end

    private

      def registry_names
        @registry_names ||= []
      end
  end
end
