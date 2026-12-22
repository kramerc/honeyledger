class Lunchflow::RefreshJob < ApplicationJob
  queue_as :default

  def perform(lunchflow_connection_id = nil)
    connections = if lunchflow_connection_id
      Lunchflow::Connection.where(id: lunchflow_connection_id)
    else
      Lunchflow::Connection.where("refreshed_at IS NULL OR refreshed_at < ?", 1.day.ago)
    end

    connections.find_each do |lunchflow_connection|
      refreshed_at = Time.current
      refresh_connection(lunchflow_connection, refreshed_at)
    rescue LunchflowClient::Error => e
      lunchflow_connection.update!(error: e.message, refreshed_at: refreshed_at)
    end
  end

  private

    def refresh_connection(lunchflow_connection, refreshed_at)
      client = lunchflow_connection.client
      api_accounts = client.accounts

      api_accounts.each do |api_account|
        refresh_account(client, lunchflow_connection, api_account, refreshed_at)
      rescue LunchflowClient::Error => e
        Rails.logger.error("Lunchflow refresh failed for account #{api_account["id"]}: #{e.message}")
      end

      lunchflow_connection.update!(error: nil, refreshed_at: refreshed_at)
    end

    def refresh_account(client, lunchflow_connection, api_account, refreshed_at)
      lf_account = Lunchflow::Account.find_or_initialize_by(
        connection: lunchflow_connection,
        remote_id: api_account["id"]
      )
      lf_account.name = api_account["name"]
      lf_account.institution_name = api_account["institution_name"]
      lf_account.institution_logo = api_account["institution_logo"]
      lf_account.provider = api_account["provider"]
      lf_account.currency = api_account["currency"]
      lf_account.status = api_account["status"]
      lf_account.last_seen_at = refreshed_at
      # Persist the appearance in the latest refresh BEFORE per-account API
      # calls so a transient balance or transactions failure doesn't leave a
      # still-active account looking stale on the integrations page.
      lf_account.save!

      balance_data = client.balance(api_account["id"])
      lf_account.balance = balance_data["amount"].to_s
      lf_account.currency ||= balance_data["currency"]
      # Lunch Flow reports no balance date, so record when the balance last moved.
      # An unchanged balance leaves the row untouched (save! skips a clean record).
      lf_account.balance_changed_at = refreshed_at if lf_account.balance_changed? || lf_account.balance_changed_at.nil?

      lf_account.hold_summary_broadcasts do
        lf_account.save!
        refresh_transactions(client, lf_account)
        refresh_holdings(client, lf_account)
      end

      Lunchflow::ImportTransactionsJob.perform_later(lunchflow_account_id: lf_account.id) if lf_account.linked?
    end

    def refresh_transactions(client, lf_account)
      api_transactions = client.transactions(lf_account.remote_id)
      api_transactions.each do |api_txn|
        # Skip transactions with no ID (can't upsert without identifier)
        next if api_txn["id"].nil?

        lf_transaction = Lunchflow::Transaction.find_or_initialize_by(
          account: lf_account,
          remote_id: api_txn["id"]
        )
        lf_transaction.amount = api_txn["amount"].to_s
        lf_transaction.currency = api_txn["currency"]
        lf_transaction.description = api_txn["description"]
        lf_transaction.merchant = api_txn["merchant"]
        lf_transaction.pending = api_txn["isPending"]
        lf_transaction.date = api_txn["date"]
        # Advance synced_at only when the row is new or its data changed. The import
        # job re-syncs rows whose synced_at is ahead of their ledger transaction's, so
        # stamping unchanged rows would rewrite every imported transaction on every
        # refresh. save! issues no UPDATE for an unchanged row.
        lf_transaction.synced_at = Time.current if lf_transaction.changed?
        lf_transaction.save!
      end
    end

    # Replaces the account's holdings snapshot. Lunch Flow's holdings carry no
    # stable id, so the whole set is swapped in one DB transaction. An empty
    # set (or a 501, which the client returns as empty) clears it. Any other
    # API error keeps the previous snapshot and lets the rest of the refresh
    # carry on; holdings never set the connection's error. A holding in a
    # currency the ledger doesn't know also keeps the previous snapshot: with
    # no stable id there is no way to keep just that one row.
    def refresh_holdings(client, lunchflow_account)
      holdings_data = client.holdings(lunchflow_account.remote_id)
      api_holdings = holdings_data[:holdings]
      holding_attributes = api_holdings.map { |api_holding| Lunchflow::Holding.attributes_from_api(api_holding, account: lunchflow_account) }

      if holding_attributes.any?(&:nil?)
        Rails.logger.warn("Lunchflow holdings refresh skipped for account #{lunchflow_account.remote_id}: a holding's currency is unknown")
        return
      end

      lunchflow_account.update_holdings_snapshot do
        lunchflow_account.holdings.delete_all
        holding_attributes.each { |attributes| lunchflow_account.holdings.create!(attributes) }
        lunchflow_account.update!(holdings_total_value: holdings_total_value(lunchflow_account, holdings_data))
      end
    rescue LunchflowClient::Error => e
      Rails.logger.error("Lunchflow holdings refresh failed for account #{lunchflow_account.remote_id}: #{e.message}")
    end

    # The reported total, kept only when it is in the account's currency (or
    # names none), since it is subtracted from the account's balance.
    def holdings_total_value(lunchflow_account, holdings_data)
      return if holdings_data[:holdings].empty?

      total_currency = holdings_data[:currency]
      holdings_data[:total_value] if total_currency.blank? || total_currency.casecmp?(lunchflow_account.currency.to_s)
    end
end
