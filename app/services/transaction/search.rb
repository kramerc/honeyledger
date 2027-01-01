class Transaction::Search
  # Keep one row per transaction, including matches on multiple fields.
  # Subqueries also let uncategorized rows match the other fields.
  def self.call(user, query)
    scope = user.transactions
    return scope if query.blank?

    pattern = "%#{Transaction.sanitize_sql_like(query.strip)}%"
    accounts = user.accounts.where("accounts.name ILIKE ?", pattern).select(:id)
    categories = user.categories.where("categories.name ILIKE ?", pattern).select(:id)

    scope.where("transactions.description ILIKE ?", pattern)
      .or(scope.where(src_account_id: accounts))
      .or(scope.where(dest_account_id: accounts))
      .or(scope.where(category_id: categories))
  end
end
