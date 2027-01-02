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
      .or(scope.where(id: source_matches(user, pattern)))
  end

  # Sources stay attached to the originals after a merge. Project their
  # result ID inside the subquery so only the visible row is paginated.
  def self.sourced_ids(user, sources)
    user.transactions.where(id: sources.select(:transaction_id))
      .select("COALESCE(transactions.merged_into_id, transactions.id)")
  end

  # A wallet row stores no description; its counterparty is the address the
  # importer writes into the ledger description.
  def self.source_matches(user, pattern)
    simplefin = Simplefin::Transaction.where(account: user.simplefin_accounts)
      .where("description ILIKE ?", pattern)
    lunchflow = Lunchflow::Transaction.where(account: user.lunchflow_accounts)
      .where("description ILIKE :pattern OR merchant ILIKE :pattern", pattern: pattern)
    csv = Csv::Transaction.where(import: user.csv_imports).where("description ILIKE ?", pattern)
    blockchain = Blockchain::Transaction.where(account: user.blockchain_accounts)
      .where("counterparty ILIKE ?", pattern)

    sources = TransactionSource.where(sourceable: [ simplefin, lunchflow, csv, blockchain ])
    sourced_ids(user, sources)
  end
  private_class_method :source_matches
end
