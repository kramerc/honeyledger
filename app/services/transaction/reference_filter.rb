# Resolve every selected ID against the owner before matching rows or reopening
# a search. Only the explicit Uncategorized choice can match a SQL NULL.
class Transaction::ReferenceFilter
  ACCOUNT_KEYS = %i[account_ids from_account_ids to_account_ids].freeze
  LABELS = { account_ids: "Account", from_account_ids: "From", to_account_ids: "To", category_ids: "Category" }.freeze
  UNCATEGORIZED = "uncategorized"

  attr_reader :params, :missing

  def self.params_from(input)
    LABELS.keys.index_with do |key|
      Array.wrap(input[key] || input[key.to_s]).map(&:to_s).uniq
    end.compact_blank
  end

  def initialize(user, input)
    @params = self.class.params_from(input)
    account_ids = params.values_at(*ACCOUNT_KEYS).compact.flatten.uniq
    category_ids = params.fetch(:category_ids, []) - [ UNCATEGORIZED ]
    @accounts = user.accounts.where(id: account_ids).index_by { |account| account.id.to_s }
    @categories = user.categories.where(id: category_ids).index_by { |category| category.id.to_s }
    @missing = "account" unless (account_ids - @accounts.keys).empty?
    @missing = "category" unless (category_ids - @categories.keys).empty?
  end

  def apply(scope)
    return scope.none if missing

    if (ids = params[:account_ids])
      scope = scope.where(src_account_id: ids).or(scope.where(dest_account_id: ids))
    end
    scope = scope.where(src_account_id: params[:from_account_ids]) if params[:from_account_ids]
    scope = scope.where(dest_account_id: params[:to_account_ids]) if params[:to_account_ids]
    if (ids = params[:category_ids])
      scope = scope.where(category_id: ids.map { |id| id unless id == UNCATEGORIZED })
    end
    scope
  end

  def label(key, id)
    if key == :category_ids
      return "Uncategorized" if id == UNCATEGORIZED
      @categories[id]&.name || "Unavailable category"
    else
      account = @accounts[id]
      account ? "#{account.name} (#{account.kind})" : "Unavailable account"
    end
  end
end
