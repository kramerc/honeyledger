class CreateSimplefinHoldings < ActiveRecord::Migration[8.1]
  def change
    create_table :simplefin_holdings do |t|
      t.references :account, null: false, foreign_key: { to_table: :simplefin_accounts }, index: false
      t.string :remote_id, default: "", null: false
      t.string :symbol, default: "", null: false
      t.string :name, default: "", null: false
      t.string :currency, default: "", null: false
      t.decimal :shares, default: 0, null: false
      t.decimal :purchase_price
      t.decimal :market_value_minor, precision: 78, scale: 0, default: 0, null: false
      t.decimal :cost_basis_minor, precision: 78, scale: 0
      t.datetime :remote_created_at
      t.jsonb :extra, default: {}, null: false
      t.datetime :last_seen_at
      t.timestamps
    end

    add_index :simplefin_holdings, [ :account_id, :remote_id ], unique: true
  end
end
