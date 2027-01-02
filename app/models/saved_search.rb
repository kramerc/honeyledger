class SavedSearch < ApplicationRecord
  belongs_to :user

  # Only durable search inputs belong here. Pagination and selection are transient.
  # A new transaction filter must add its parameter, or saving drops that filter.
  SCALAR_CRITERIA = %w[q period from_date to_date exact_amount min_amount max_amount currency account_id show_excluded].freeze
  CRITERIA = (SCALAR_CRITERIA + %w[transaction_type cleared_status sources]).freeze

  # The criteria carried in the transactions URL's query string. An account page
  # has its account in the path.
  ARRAY_CRITERIA = Transaction::ReferenceFilter::LABELS.keys.map(&:to_s).freeze
  QUERY_CRITERIA = (CRITERIA - %w[account_id] + ARRAY_CRITERIA).freeze

  # PostgreSQL can't store a null byte in text or jsonb.
  normalizes :search_name, with: ->(search_name) { search_name.delete("\0").strip }
  validates :search_name, presence: true, length: { maximum: 100 }
  validate :references_available, on: :create

  def self.criteria_from(params)
    params.slice(*SCALAR_CRITERIA).permit(*SCALAR_CRITERIA).to_h
      .merge(Transaction::AttributeFilter.new(params).params)
      .transform_values { |value| value.is_a?(String) ? value.delete("\0") : value }
      .compact_blank
      .merge(Transaction::ReferenceFilter.params_from(params))
  end

  # Criteria from a request hold the account ID as text.
  def self.repoint_accounts(user, from:, to:)
    source_ids = from.map(&:to_s)
    # Account::Merge holds these locks through commit. Concurrent merges must
    # read the latest criteria before replacing the entire JSON value.
    user.saved_searches.lock.find_each do |search|
      criteria = search.criteria
      criteria["account_id"] = to.to_s if source_ids.include?(criteria["account_id"].to_s)
      Transaction::ReferenceFilter::ACCOUNT_KEYS.each do |key|
        next unless (ids = criteria[key.to_s])

        criteria[key.to_s] = ids.map { |id| source_ids.include?(id.to_s) ? to.to_s : id }.uniq
      end
      search.save! if search.criteria_changed?
    end
  end

  # Keep deleted IDs so a missing reference never broadens the search.
  def missing_reference
    if criteria.key?("account_id")
      account_id = criteria["account_id"].to_s
      return "account" unless account_id.match?(/\A[0-9]+\z/) && user.accounts.exists?(id: account_id)
    end
    Transaction::ReferenceFilter.new(user, criteria).missing
  end

  def stale?
    missing_reference.present?
  end

  def search_params
    criteria.slice(*QUERY_CRITERIA)
  end

  private
    def references_available
      if (missing = missing_reference)
        errors.add(:base, "This #{missing} is no longer available.")
      end
    end
end
