class SavedSearch < ApplicationRecord
  belongs_to :user

  # Only durable search inputs belong here. Pagination and selection are transient.
  CRITERIA = %w[q account_id show_excluded].freeze

  normalizes :name, with: ->(name) { name.strip }
  validates :name, presence: true, length: { maximum: 100 }
  validate :account_available, on: :create

  def self.criteria_from(params)
    params.slice(*CRITERIA).permit(*CRITERIA).to_h.compact_blank
  end

  # Keep the original ID after deletion so a missing account never turns
  # an account search into a ledger-wide one.
  def stale?
    return false unless criteria.key?("account_id")

    account_id = criteria["account_id"].to_s
    !account_id.match?(/\A[0-9]+\z/) || !user.accounts.exists?(id: account_id)
  end

  def search_params
    criteria.slice(*CRITERIA).except("account_id")
  end

  private
    def account_available
      errors.add(:base, "This account is no longer available.") if stale?
    end
end
