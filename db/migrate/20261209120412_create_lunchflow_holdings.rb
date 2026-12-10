# Mirrors Lunch Flow's per-account holdings snapshot. Columns follow the spec
# for GET /accounts/{accountId}/holdings: the security identifiers are
# nullable there, name and currency are not. Amounts arrive as JSON numbers
# and are scaled to minor units with the holding currency's decimal places.
class CreateLunchflowHoldings < ActiveRecord::Migration[8.1]
  def change
    create_table :lunchflow_holdings do |t|
      t.references :account, null: false, foreign_key: { to_table: :lunchflow_accounts }
      t.string :symbol
      t.string :name, default: "", null: false
      t.string :currency, default: "", null: false
      t.string :cusip
      t.string :figi
      t.string :isin
      t.decimal :shares, null: false
      t.decimal :price
      t.decimal :market_value_minor, precision: 78, scale: 0, null: false
      t.decimal :cost_basis_minor, precision: 78, scale: 0
      t.jsonb :raw, default: {}, null: false
      t.timestamps
    end

    add_column :lunchflow_accounts, :holdings_total_value, :decimal
  end
end
