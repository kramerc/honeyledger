class AddRefreshRequestedAtToConnections < ActiveRecord::Migration[8.1]
  def change
    add_column :simplefin_connections, :refresh_requested_at, :datetime
    add_column :lunchflow_connections, :refresh_requested_at, :datetime
    add_column :blockchain_connections, :refresh_requested_at, :datetime
  end
end
