class AccountSource < ApplicationRecord
  belongs_to :account
  belongs_to :sourceable, polymorphic: true

  after_create_commit :enqueue_source_import
  # The account summary header lists the account's sources.
  after_commit :broadcast_account_summary, on: %i[ create destroy ]

  private

    # Looked up afresh: when the account itself is being destroyed its source
    # rows go with it, and there is no header left to update.
    def broadcast_account_summary
      Account.find_by(id: account_id)&.broadcast_summary_update
    end

    def enqueue_source_import
      case sourceable
      when Simplefin::Account
        Simplefin::ImportTransactionsJob.perform_later(simplefin_account_id: sourceable_id)
      when Lunchflow::Account
        Lunchflow::ImportTransactionsJob.perform_later(lunchflow_account_id: sourceable_id)
      when Blockchain::Account
        Blockchain::ImportTransactionsJob.perform_later(blockchain_account_id: sourceable_id)
      end
    end
end
