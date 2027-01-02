class CreateSavedSearches < ActiveRecord::Migration[8.1]
  def change
    create_table :saved_searches do |table|
      table.references :user, null: false, foreign_key: true
      table.string :search_name, default: "", null: false
      table.jsonb :criteria, default: {}, null: false
      table.timestamps
    end
  end
end
