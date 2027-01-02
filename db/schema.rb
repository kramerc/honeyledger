# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_31_232000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "account_sources", force: :cascade do |t|
    t.bigint "account_id", null: false
    t.string "sourceable_type", null: false
    t.bigint "sourceable_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id", "sourceable_type", "sourceable_id"], name: "index_account_sources_on_account_and_sourceable", unique: true
    t.index ["account_id"], name: "index_account_sources_on_account_id"
    t.index ["sourceable_type", "sourceable_id"], name: "index_account_sources_on_sourceable", unique: true
  end

  create_table "accounts", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "currency_id"
    t.integer "kind", null: false
    t.string "name", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.boolean "virtual", default: false, null: false
    t.decimal "balance_minor", precision: 78
    t.index "user_id, kind, lower((name)::text)", name: "index_accounts_on_user_id_kind_lower_name", unique: true
    t.index ["currency_id"], name: "index_accounts_on_currency_id"
    t.index ["user_id", "kind"], name: "index_accounts_on_user_id_and_kind"
    t.index ["user_id"], name: "index_accounts_on_user_id"
  end

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "blockchain_accounts", force: :cascade do |t|
    t.bigint "connection_id", null: false
    t.string "remote_id", default: "", null: false
    t.string "name", default: "", null: false
    t.string "currency", default: "", null: false
    t.string "balance"
    t.datetime "last_seen_at"
    t.datetime "balance_changed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["connection_id", "remote_id"], name: "index_blockchain_accounts_on_connection_id_and_remote_id", unique: true
    t.index ["connection_id"], name: "index_blockchain_accounts_on_connection_id"
  end

  create_table "blockchain_addresses", force: :cascade do |t|
    t.bigint "connection_id", null: false
    t.integer "branch", null: false
    t.integer "index", null: false
    t.string "address", default: "", null: false
    t.boolean "used", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["connection_id", "address"], name: "index_blockchain_addresses_on_connection_id_and_address", unique: true
    t.index ["connection_id", "branch", "index"], name: "idx_on_connection_id_branch_index_83cb7f39ff", unique: true
    t.index ["connection_id"], name: "index_blockchain_addresses_on_connection_id"
  end

  create_table "blockchain_connections", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "chain", default: "", null: false
    t.string "name", default: "", null: false
    t.string "identifier", default: "", null: false
    t.string "error"
    t.datetime "refreshed_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "refresh_requested_at"
    t.index ["refreshed_at"], name: "index_blockchain_connections_on_refreshed_at"
    t.index ["user_id", "chain", "identifier"], name: "idx_on_user_id_chain_identifier_f0a59620d5", unique: true
    t.index ["user_id"], name: "index_blockchain_connections_on_user_id"
  end

  create_table "blockchain_transactions", force: :cascade do |t|
    t.bigint "account_id", null: false
    t.string "remote_id", default: "", null: false
    t.string "txid", default: "", null: false
    t.string "kind", default: "transfer", null: false
    t.string "amount", default: "0", null: false
    t.string "counterparty"
    t.integer "block_height"
    t.datetime "transacted_at"
    t.boolean "confirmed", default: false, null: false
    t.datetime "synced_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id", "remote_id"], name: "index_blockchain_transactions_on_account_id_and_remote_id", unique: true
    t.index ["account_id"], name: "index_blockchain_transactions_on_account_id"
    t.index ["synced_at"], name: "index_blockchain_transactions_on_synced_at"
    t.index ["txid"], name: "index_blockchain_transactions_on_txid"
  end

  create_table "categories", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "icon"
    t.string "name"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["user_id"], name: "index_categories_on_user_id"
  end

  create_table "csv_imports", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "account_id", null: false
    t.string "state", default: "pending", null: false
    t.jsonb "column_mappings", default: {}, null: false
    t.datetime "parsed_at"
    t.datetime "imported_at"
    t.text "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id", "created_at"], name: "index_csv_imports_on_account_id_and_created_at"
    t.index ["account_id"], name: "index_csv_imports_on_account_id"
    t.index ["user_id"], name: "index_csv_imports_on_user_id"
  end

  create_table "csv_transactions", force: :cascade do |t|
    t.bigint "import_id", null: false
    t.integer "row_index", null: false
    t.datetime "transacted_at", null: false
    t.datetime "posted_at"
    t.string "description", default: "", null: false
    t.decimal "amount_minor", precision: 78, null: false
    t.datetime "synced_at"
    t.jsonb "raw", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "remote_id"
    t.index ["import_id", "row_index"], name: "index_csv_transactions_on_import_id_and_row_index", unique: true
    t.index ["import_id"], name: "index_csv_transactions_on_import_id"
    t.index ["remote_id", "import_id"], name: "index_csv_transactions_on_remote_id_and_import_id", where: "(remote_id IS NOT NULL)"
    t.index ["synced_at"], name: "index_csv_transactions_on_synced_at"
  end

  create_table "currencies", force: :cascade do |t|
    t.boolean "active", default: true, null: false
    t.string "code", limit: 10, null: false
    t.datetime "created_at", null: false
    t.integer "decimal_places", default: 2, null: false
    t.integer "kind", default: 0, null: false
    t.string "name", null: false
    t.string "symbol", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_currencies_on_code", unique: true
    t.index ["kind"], name: "index_currencies_on_kind"
  end

  create_table "import_rules", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "account_id"
    t.string "match_pattern", null: false
    t.integer "match_type", default: 0, null: false
    t.integer "priority", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "exclude", default: false, null: false
    t.index "user_id, match_type, lower((match_pattern)::text)", name: "index_import_rules_on_user_match_type_lower_pattern", unique: true
    t.index ["account_id"], name: "index_import_rules_on_account_id"
    t.index ["user_id"], name: "index_import_rules_on_user_id"
  end

  create_table "lunchflow_accounts", force: :cascade do |t|
    t.bigint "connection_id", null: false
    t.integer "remote_id", null: false
    t.string "name"
    t.string "institution_name"
    t.string "institution_logo"
    t.string "provider"
    t.string "currency"
    t.string "status"
    t.string "balance"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "last_seen_at"
    t.datetime "balance_changed_at"
    t.decimal "holdings_total_value"
    t.index ["connection_id", "remote_id"], name: "index_lunchflow_accounts_on_connection_id_and_remote_id", unique: true
    t.index ["connection_id"], name: "index_lunchflow_accounts_on_connection_id"
  end

  create_table "lunchflow_connections", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "api_key", null: false
    t.string "error"
    t.datetime "refreshed_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "refresh_requested_at"
    t.index ["refreshed_at"], name: "index_lunchflow_connections_on_refreshed_at"
    t.index ["user_id"], name: "index_lunchflow_connections_on_user_id", unique: true
  end

  create_table "lunchflow_holdings", force: :cascade do |t|
    t.bigint "account_id", null: false
    t.string "symbol"
    t.string "name", default: "", null: false
    t.string "currency", default: "", null: false
    t.string "cusip"
    t.string "figi"
    t.string "isin"
    t.decimal "shares", null: false
    t.decimal "price"
    t.decimal "market_value_minor", precision: 78, null: false
    t.decimal "cost_basis_minor", precision: 78
    t.jsonb "raw", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id"], name: "index_lunchflow_holdings_on_account_id"
  end

  create_table "lunchflow_transactions", force: :cascade do |t|
    t.bigint "account_id", null: false
    t.string "remote_id"
    t.string "amount"
    t.string "currency"
    t.string "description"
    t.string "merchant"
    t.boolean "pending"
    t.date "date"
    t.datetime "synced_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id", "remote_id"], name: "index_lunchflow_transactions_on_account_id_and_remote_id", unique: true
    t.index ["account_id"], name: "index_lunchflow_transactions_on_account_id"
    t.index ["synced_at"], name: "index_lunchflow_transactions_on_synced_at"
  end

  create_table "passkeys", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "external_id", null: false
    t.text "public_key", default: "", null: false
    t.bigint "sign_count", default: 0, null: false
    t.string "nickname", default: "", null: false
    t.datetime "last_used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["external_id"], name: "index_passkeys_on_external_id", unique: true
    t.index ["user_id"], name: "index_passkeys_on_user_id"
  end

  create_table "saved_searches", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "search_name", default: "", null: false
    t.jsonb "criteria", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_saved_searches_on_user_id"
  end

  create_table "sessions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "ip_address", default: "", null: false
    t.string "user_agent", default: "", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "simplefin_accounts", force: :cascade do |t|
    t.string "available_balance"
    t.string "balance"
    t.datetime "balance_date", precision: nil
    t.datetime "created_at", null: false
    t.string "currency"
    t.jsonb "extra"
    t.string "name"
    t.jsonb "org"
    t.string "remote_id"
    t.bigint "connection_id", null: false
    t.datetime "updated_at", null: false
    t.string "conn_id"
    t.datetime "last_seen_at"
    t.index ["connection_id"], name: "index_simplefin_accounts_on_connection_id"
  end

  create_table "simplefin_connections", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "refreshed_at", precision: nil
    t.datetime "updated_at", null: false
    t.string "url"
    t.bigint "user_id", null: false
    t.jsonb "errlist", default: [], null: false
    t.datetime "refresh_requested_at"
    t.index ["refreshed_at"], name: "index_simplefin_connections_on_refreshed_at"
    t.index ["user_id"], name: "index_simplefin_connections_on_user_id", unique: true
  end

  create_table "simplefin_holdings", force: :cascade do |t|
    t.bigint "account_id", null: false
    t.string "remote_id", default: "", null: false
    t.string "symbol", default: "", null: false
    t.string "name", default: "", null: false
    t.string "currency", default: "", null: false
    t.decimal "shares", default: "0.0", null: false
    t.decimal "purchase_price"
    t.decimal "market_value_minor", precision: 78, default: "0", null: false
    t.decimal "cost_basis_minor", precision: 78
    t.datetime "remote_created_at"
    t.jsonb "extra", default: {}, null: false
    t.datetime "last_seen_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id", "remote_id"], name: "index_simplefin_holdings_on_account_id_and_remote_id", unique: true
  end

  create_table "simplefin_transactions", force: :cascade do |t|
    t.string "amount"
    t.datetime "created_at", null: false
    t.string "description"
    t.jsonb "extra"
    t.boolean "pending"
    t.datetime "posted", precision: nil
    t.string "remote_id"
    t.bigint "account_id", null: false
    t.datetime "synced_at", precision: nil
    t.datetime "transacted_at", precision: nil
    t.datetime "updated_at", null: false
    t.index ["account_id"], name: "index_simplefin_transactions_on_account_id"
    t.index ["synced_at"], name: "index_simplefin_transactions_on_synced_at"
  end

  create_table "transaction_sources", force: :cascade do |t|
    t.bigint "transaction_id", null: false
    t.string "sourceable_type", null: false
    t.bigint "sourceable_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "direction_overridden", default: false, null: false
    t.index ["direction_overridden"], name: "index_transaction_sources_on_direction_overridden", where: "direction_overridden"
    t.index ["sourceable_type", "sourceable_id"], name: "index_transaction_sources_on_sourceable", unique: true
    t.index ["transaction_id", "sourceable_type", "sourceable_id"], name: "index_transaction_sources_on_transaction_and_sourceable", unique: true
    t.index ["transaction_id"], name: "index_transaction_sources_on_transaction_id"
  end

  create_table "transactions", force: :cascade do |t|
    t.decimal "amount_minor", precision: 78, default: "0", null: false
    t.bigint "category_id"
    t.datetime "cleared_at", precision: nil
    t.datetime "created_at", null: false
    t.bigint "currency_id", null: false
    t.string "description", default: "", null: false
    t.bigint "dest_account_id", null: false
    t.decimal "fx_amount_minor", precision: 78
    t.bigint "fx_currency_id"
    t.text "notes", default: "", null: false
    t.bigint "parent_transaction_id"
    t.datetime "reconciled_at", precision: nil
    t.boolean "split", default: false, null: false
    t.bigint "src_account_id", null: false
    t.datetime "synced_at", precision: nil
    t.datetime "transacted_at", precision: nil, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.boolean "opening_balance", default: false, null: false
    t.bigint "merged_into_id"
    t.datetime "excluded_at"
    t.index ["category_id"], name: "index_transactions_on_category_id"
    t.index ["currency_id"], name: "index_transactions_on_currency_id"
    t.index ["dest_account_id"], name: "index_transactions_on_dest_account_id"
    t.index ["excluded_at"], name: "index_transactions_on_excluded_at", where: "(excluded_at IS NOT NULL)"
    t.index ["fx_currency_id"], name: "index_transactions_on_fx_currency_id"
    t.index ["merged_into_id"], name: "index_transactions_on_merged_into_id"
    t.index ["parent_transaction_id"], name: "index_transactions_on_parent_transaction_id"
    t.index ["src_account_id"], name: "index_transactions_on_src_account_id"
    t.index ["user_id", "split"], name: "index_transactions_on_user_id_and_split"
    t.index ["user_id", "transacted_at"], name: "index_transactions_on_user_id_and_transacted_at"
    t.index ["user_id"], name: "index_transactions_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "email", default: "", null: false
    t.string "password_digest", default: "", null: false
    t.datetime "updated_at", null: false
    t.string "webauthn_id", null: false
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["webauthn_id"], name: "index_users_on_webauthn_id", unique: true
  end

  create_table "webauthn_challenges", force: :cascade do |t|
    t.bigint "user_id"
    t.string "purpose", default: "", null: false
    t.string "challenge", default: "", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_webauthn_challenges_on_expires_at"
    t.index ["user_id"], name: "index_webauthn_challenges_on_user_id"
  end

  add_foreign_key "account_sources", "accounts"
  add_foreign_key "accounts", "currencies"
  add_foreign_key "accounts", "users"
  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "blockchain_accounts", "blockchain_connections", column: "connection_id"
  add_foreign_key "blockchain_addresses", "blockchain_connections", column: "connection_id"
  add_foreign_key "blockchain_connections", "users"
  add_foreign_key "blockchain_transactions", "blockchain_accounts", column: "account_id"
  add_foreign_key "categories", "users"
  add_foreign_key "csv_imports", "accounts"
  add_foreign_key "csv_imports", "users"
  add_foreign_key "csv_transactions", "csv_imports", column: "import_id"
  add_foreign_key "import_rules", "accounts"
  add_foreign_key "import_rules", "users"
  add_foreign_key "lunchflow_accounts", "lunchflow_connections", column: "connection_id"
  add_foreign_key "lunchflow_connections", "users"
  add_foreign_key "lunchflow_holdings", "lunchflow_accounts", column: "account_id"
  add_foreign_key "lunchflow_transactions", "lunchflow_accounts", column: "account_id"
  add_foreign_key "passkeys", "users"
  add_foreign_key "saved_searches", "users"
  add_foreign_key "sessions", "users"
  add_foreign_key "simplefin_accounts", "simplefin_connections", column: "connection_id"
  add_foreign_key "simplefin_connections", "users"
  add_foreign_key "simplefin_holdings", "simplefin_accounts", column: "account_id"
  add_foreign_key "simplefin_transactions", "simplefin_accounts", column: "account_id"
  add_foreign_key "transaction_sources", "transactions"
  add_foreign_key "transactions", "accounts", column: "dest_account_id"
  add_foreign_key "transactions", "accounts", column: "src_account_id"
  add_foreign_key "transactions", "categories"
  add_foreign_key "transactions", "currencies"
  add_foreign_key "transactions", "currencies", column: "fx_currency_id"
  add_foreign_key "transactions", "transactions", column: "merged_into_id"
  add_foreign_key "transactions", "transactions", column: "parent_transaction_id"
  add_foreign_key "transactions", "users"
  add_foreign_key "webauthn_challenges", "users"
end
