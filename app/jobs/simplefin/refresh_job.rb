class Simplefin::RefreshJob < ApplicationJob
  queue_as :default

  # Holding fields stored in their own columns; anything else lands in `extra`.
  HOLDING_ATTRIBUTE_KEYS = %w[id symbol description currency shares purchase_price market_value cost_basis created].freeze

  def perform(simplefin_connection_id = nil)
    connections = if simplefin_connection_id
      Simplefin::Connection.where(id: simplefin_connection_id)
    else
      Simplefin::Connection.where("refreshed_at IS NULL OR refreshed_at < ?", 1.day.ago)
    end

    connections.find_each do |simplefin_connection|
      refreshed_at = Time.current
      simplefin_client = simplefin_connection.client
      simplefin_accounts = simplefin_client.accounts(start_date: 1.month.ago.to_i)

      connections_by_id = (simplefin_accounts["connections"] || []).index_by { |connection| connection["conn_id"] }

      simplefin_accounts["accounts"].each do |sf_account_data|
        refresh_account(simplefin_connection, connections_by_id, sf_account_data, refreshed_at)
      rescue => e
        Rails.logger.error("SimpleFIN refresh failed for account #{sf_account_data["id"]}: #{e.message}")
      end

      simplefin_connection.errlist = simplefin_accounts["errlist"] || []
      simplefin_connection.update!(refreshed_at: refreshed_at)
    end
  end

  private

    def refresh_account(simplefin_connection, connections_by_id, sf_account_data, refreshed_at)
      sf_account = Simplefin::Account.find_or_initialize_by(
        connection: simplefin_connection,
        remote_id: sf_account_data["id"],
      )
      sf_account.conn_id = sf_account_data["conn_id"]
      sf_account.org = connections_by_id[sf_account_data["conn_id"]]
      sf_account.name = sf_account_data["name"]
      sf_account.currency = sf_account_data["currency"]
      sf_account.balance = sf_account_data["balance"]
      sf_account.available_balance = sf_account_data["available-balance"]
      sf_account.balance_date = sf_account_data["balance-date"] ? Time.at(sf_account_data["balance-date"]) : nil
      sf_account.extra = sf_account_data["extra"]
      sf_account.last_seen_at = refreshed_at
      sf_account.hold_summary_broadcasts do
        sf_account.save!
        refresh_transactions(sf_account, sf_account_data["transactions"])
        refresh_holdings(sf_account, sf_account_data["holdings"], refreshed_at) if sf_account_data.key?("holdings")
      end

      Simplefin::ImportTransactionsJob.perform_later(simplefin_account_id: sf_account.id) if sf_account.linked?
    end

    def refresh_transactions(sf_account, transactions_data)
      transactions_data.each do |sf_transaction_data|
        sf_transaction = Simplefin::Transaction.find_or_initialize_by(
          account: sf_account,
          remote_id: sf_transaction_data["id"]
        )
        sf_transaction.posted = sf_transaction_data["posted"]&.positive? ? Time.at(sf_transaction_data["posted"]) : nil
        sf_transaction.amount = sf_transaction_data["amount"]
        sf_transaction.description = sf_transaction_data["description"]
        sf_transaction.transacted_at = sf_transaction_data["transacted-at"] ? Time.at(sf_transaction_data["transacted-at"]) : nil
        sf_transaction.pending = sf_transaction_data["pending"]
        sf_transaction.extra = sf_transaction_data["extra"]
        # Advance synced_at only when the row is new or its data changed. The import
        # job re-syncs rows whose synced_at is ahead of their ledger transaction's, so
        # stamping unchanged rows would rewrite every imported transaction on every
        # refresh. save! issues no UPDATE for an unchanged row.
        sf_transaction.synced_at = Time.current if sf_transaction.changed?
        sf_transaction.save!
      end
    end

    # Replaces the account's holdings with the response's, as a snapshot: each
    # holding is upserted by remote id, and any the response no longer lists is
    # deleted. Only a full accounts request may reach here; a balances-only
    # response sends an empty array even when positions exist.
    def refresh_holdings(sf_account, holdings_data, refreshed_at)
      holdings_data = Array(holdings_data)

      sf_account.update_holdings_snapshot do
        holdings_data.each do |holding_data|
          holding = sf_account.holdings.find_or_initialize_by(remote_id: holding_data["id"].to_s)
          holding.symbol = holding_data["symbol"].to_s
          holding.name = holding_data["description"].to_s
          holding.currency = holding_data["currency"].to_s
          holding.shares = holding_data["shares"].presence || 0
          holding.purchase_price = holding_data["purchase_price"].presence
          holding.remote_created_at = holding_data["created"]&.positive? ? Time.at(holding_data["created"]) : nil
          holding.extra = holding_data.except(*HOLDING_ATTRIBUTE_KEYS)
          holding.last_seen_at = refreshed_at

          currency = holding.ledger_currency
          if currency.nil?
            Rails.logger.warn("SimpleFIN holding #{holding.remote_id} skipped: no known currency for #{holding.currency.presence || sf_account.currency}")
            next
          end

          # Record the currency the amounts are scaled with.
          holding.currency = currency.code
          holding.market_value = holding_data["market_value"].presence || 0
          holding.cost_basis = holding_data["cost_basis"].presence
          holding.save!
        end

        sf_account.holdings.where.not(remote_id: holdings_data.map { |holding_data| holding_data["id"].to_s }).delete_all
      end
    end
end
