require "test_helper"

class SavedSearchesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    sign_in_as(@user)
    @search = @user.saved_searches.create!(search_name: "Payments", criteria: { q: "Payment" })
  end

  test "saves only search criteria for the signed-in user and opens the first page" do
    account = accounts(:asset_account)
    cursor = Transaction::Page::Cursor.after(transactions(:one)).to_params
    assert_difference -> { @user.saved_searches.count } do
      post saved_searches_path, params: cursor.merge(q: "Payment", account_id: account.id, show_excluded: 1,
        transaction_ids: [ transactions(:one).id ], saved_search: { search_name: "  Local  ", user_id: users(:two).id })
    end
    assert_redirected_to saved_searches_path
    search = @user.saved_searches.find_by!(search_name: "Local")
    assert_equal({ "q" => "Payment", "account_id" => account.id.to_s, "show_excluded" => "1" }, search.criteria)
    get saved_search_path(search)
    assert_redirected_to account_transactions_path(account, q: "Payment", show_excluded: 1)
  end

  test "a preset is saved by name and custom dates exactly, including either open end" do
    account = accounts(:asset_account)
    [ { period: "last_month" }, { from_date: "2025-01-31", to_date: "2025-02-01" }, { from_date: "2025-01-31" },
      { to_date: "2025-02-01" } ].each_with_index do |dates, index|
      criteria = dates.merge(q: "Payment", show_excluded: "1")
      post saved_searches_path, params: criteria.merge(account_id: account.id, saved_search: { search_name: "Dates #{index}" })
      assert_redirected_to saved_searches_path
      search = @user.saved_searches.find_by!(search_name: "Dates #{index}")
      assert_equal criteria.merge(account_id: account.id.to_s).stringify_keys, search.criteria
      get saved_search_path(search)
      assert_redirected_to account_transactions_path(account, criteria)
    end
  end

  test "all account sides and category alternatives round trip on an account page" do
    account = accounts(:asset_account)
    category = @user.categories.create!(name: "Travel")
    criteria = { account_ids: [ account.id, accounts(:one).id ], from_account_ids: [ account.id ],
      to_account_ids: [ accounts(:expense_account).id ], category_ids: [ categories(:one).id, category.id, "uncategorized" ] }
    post saved_searches_path, params: criteria.merge(account_id: account.id, saved_search: { search_name: "Choices" })
    assert_redirected_to saved_searches_path
    search = @user.saved_searches.find_by!(search_name: "Choices")
    get saved_search_path(search)
    assert_redirected_to account_transactions_path(account, criteria)
    category.destroy!
    get saved_search_path(search)
    assert_redirected_to saved_searches_path
    assert_includes flash[:alert], "category is no longer available"
  end

  test "foreign references cannot be saved or reopened, including alongside uncategorized" do
    { "category" => { category_ids: [ "uncategorized", categories(:two).id ] },
      "account" => { to_account_ids: [ accounts(:two).id ] } }.each do |kind, criteria|
      assert_no_difference "SavedSearch.count" do
        post saved_searches_path, params: criteria.merge(saved_search: { search_name: "Other" })
        assert_response :unprocessable_entity
      end
      @search.update_column(:criteria, criteria)
      get saved_search_path(@search)
      assert_redirected_to saved_searches_path
      assert_includes flash[:alert], "#{kind} is no longer available"
    end
  end

  test "type, status and multiple sources reopen with the other criteria" do
    criteria = { transaction_type: "refund", cleared_status: "uncleared", sources: %w[manual csv], period: "this_year", min_amount: "12.34", currency: "USD" }
    post saved_searches_path, params: criteria.merge(saved_search: { search_name: "Refunds" })
    assert_redirected_to saved_searches_path
    search = @user.saved_searches.find_by!(search_name: "Refunds")
    assert_equal criteria.stringify_keys, search.criteria
    get saved_search_path(search)
    assert_redirected_to transactions_path(criteria)
    get transactions_path(criteria)
    assert_response :success
  end

  test "an exact amount keeps every decimal place when saved and reopened" do
    criteria = { exact_amount: "1.000000000000000001", currency: "ETH" }
    post saved_searches_path, params: criteria.merge(saved_search: { search_name: "Exact charge" })
    assert_redirected_to saved_searches_path
    search = @user.saved_searches.find_by!(search_name: "Exact charge")
    assert_equal criteria.stringify_keys, search.criteria
    get saved_search_path(search)
    assert_redirected_to transactions_path(criteria)
  end

  test "rename changes only the name and deletion removes the search" do
    get saved_searches_path
    assert_response :success
    get edit_saved_search_path(@search)
    assert_response :success
    patch saved_search_path(@search), params: { saved_search: { search_name: "New", criteria: { q: "Other" } } }
    assert_redirected_to saved_searches_path
    assert_equal "New", @search.reload.search_name
    get saved_search_path(@search)
    assert_redirected_to transactions_path(q: "Payment")
    assert_difference "SavedSearch.count", -1 do
      delete saved_search_path(@search)
    end
    assert_redirected_to saved_searches_path
  end

  test "invalid names and another user's account cannot be saved" do
    assert_no_difference "SavedSearch.count" do
      post saved_searches_path, params: { saved_search: { search_name: " " }, q: "Payment" }
      assert_response :unprocessable_entity
      post saved_searches_path, params: { saved_search: { search_name: "Other" }, account_id: accounts(:two).id }
      assert_response :unprocessable_entity
    end
    patch saved_search_path(@search), params: { saved_search: { search_name: " " } }
    assert_response :unprocessable_entity
  end

  test "a request without the expected fields is rejected" do
    assert_no_difference "SavedSearch.count" do
      post saved_searches_path, params: { saved_search: "Payments", q: "Payment" }
      assert_response :bad_request
    end
    patch saved_search_path(@search), params: { saved_search: "Payments" }
    assert_response :bad_request
  end

  test "null bytes are dropped from the name and criteria" do
    post saved_searches_path, params: { saved_search: { search_name: "Nu\0ll" }, q: "Pay\0ment" }
    assert_redirected_to saved_searches_path
    assert_equal({ "q" => "Payment" }, @user.saved_searches.find_by!(search_name: "Null").criteria)
  end

  test "a deleted account redirects to the saved list with a warning" do
    account = @user.accounts.create!(name: "Temporary", kind: :asset, currency: currencies(:usd))
    search = @user.saved_searches.create!(search_name: "Temporary", criteria: { account_id: account.id })
    account.destroy!
    get saved_search_path(search)
    assert_redirected_to saved_searches_path
    assert flash[:alert].present?
  end

  test "another user's search is inaccessible for all member actions" do
    search = users(:two).saved_searches.create!(search_name: "Other")
    get saved_search_path(search)
    assert_response :not_found
    get edit_saved_search_path(search)
    assert_response :not_found
    patch saved_search_path(search), params: { saved_search: { search_name: "Changed" } }
    assert_response :not_found
    delete saved_search_path(search)
    assert_response :not_found
    assert_equal "Other", search.reload.search_name
  end
end
