class SavedSearch < ApplicationRecord
  belongs_to :user

  # Only durable search inputs belong here. Pagination and selection are transient.
  # A new transaction filter must add its parameter, or saving drops that filter.
  SCALAR_CRITERIA = %w[q period from_date to_date exact_amount min_amount max_amount currency account_id show_excluded].freeze
  CRITERIA = (SCALAR_CRITERIA + %w[transaction_type cleared_status sources]).freeze

  # The criteria carried in the transactions URL's query string. An account page
  # has its account in the path.
  QUERY_CRITERIA = (CRITERIA - %w[account_id]).freeze

  # PostgreSQL can't store a null byte in text or jsonb.
  normalizes :search_name, with: ->(search_name) { search_name.delete("\0").strip }
  validates :search_name, presence: true, length: { maximum: 100 }
  validate :account_available, on: :create

  def self.criteria_from(params)
    params.slice(*SCALAR_CRITERIA).permit(*SCALAR_CRITERIA).to_h
      .merge(Transaction::AttributeFilter.new(params).params)
      .transform_values { |value| value.is_a?(String) ? value.delete("\0") : value }
      .compact_blank
  end

  # Criteria from a request hold the account ID as text.
  def self.repoint_accounts(user, from:, to:)
    user.saved_searches.where("criteria->>'account_id' IN (?)", from.map(&:to_s))
      .update_all([ "criteria = jsonb_set(criteria, '{account_id}', to_jsonb(?::text))", to.to_s ])
  end

  # Keep the original ID after deletion so a missing account never turns
  # an account search into a ledger-wide one.
  def stale?
    return false unless criteria.key?("account_id")

    account_id = criteria["account_id"].to_s
    !account_id.match?(/\A[0-9]+\z/) || !user.accounts.exists?(id: account_id)
  end

  def search_params
    criteria.slice(*QUERY_CRITERIA)
  end

  private
    def account_available
      errors.add(:base, "This account is no longer available.") if stale?
    end
end
