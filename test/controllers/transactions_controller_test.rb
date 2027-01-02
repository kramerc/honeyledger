require "test_helper"

class TransactionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    sign_in_as(@user)
    @transaction = transactions(:one)
  end

  test "index.json combines amount and currency with account, text and dates and rejects invalid filters" do
    get account_transactions_url(accounts(:asset_account), format: :json, q: "Asset", to_date: Date.current,
      min_amount: "49.999", max_amount: "50", currency: "USD")
    assert_response :success
    assert_equal [ @transaction.id ], response.parsed_body.pluck("id")

    get transactions_url(format: :json, exact_amount: "bad", currency: "missing")
    assert_response :unprocessable_entity
    assert_equal %w[amount currency], response.parsed_body.keys.sort
  end

  test "null bytes in a currency produce a validation error before the currency lookup" do
    [ "US\0D", "USD\0" ].each do |code|
      get transactions_url(format: :json, currency: code)
      assert_response :unprocessable_entity
      assert_equal [ "Choose a valid currency." ], response.parsed_body["currency"]
    end
  end

  test "should get index" do
    get transactions_url
    assert_response :success
  end

  test "account and category choices intersect the account page, dates, text and visibility" do
    @transaction.dup.update!(src_account: accounts(:linked_asset))
    @transaction.dup.update!(category: nil)
    @transaction.dup.update!(transacted_at: 2.months.ago)
    @transaction.dup.update!(description: "Other")
    @transaction.dup.update!(excluded_at: Time.current)
    criteria = { q: "Grocery", from_date: 1.week.ago.to_date, account_ids: [ accounts(:expense_account).id ],
      from_account_ids: [ accounts(:linked_asset).id, accounts(:asset_account).id ], to_account_ids: [ accounts(:expense_account).id ],
      category_ids: [ categories(:one).id ] }
    get account_transactions_url(accounts(:asset_account), format: :json, **criteria)
    assert_equal [ @transaction.id ], response.parsed_body.pluck("id")

    get transactions_url(**criteria), headers: { "Turbo-Frame" => "transactions" }
    assert_response :success
    get transactions_url(category_ids: [ categories(:two).id ], account_ids: [ accounts(:two).id ])
    assert_response :success
  end

  test "unavailable account or category filters return the same generic JSON error" do
    [ { category_ids: [ categories(:two).id ] }, { account_ids: [ accounts(:two).id ] },
      { category_ids: [ "uncategorized", "0" ] } ].each do |filters|
      get transactions_url(format: :json, **filters)
      assert_response :unprocessable_entity
      assert_equal({ "filters" => [ "A selected account or category is unavailable." ] }, response.parsed_body)
    end
  end

  test "unknown transaction filters never silently return the whole ledger" do
    [ { transaction_type: "unknown" }, { cleared_status: "unclear" }, { sources: %w[csv unknown] } ].each do |criteria|
      get transactions_url(format: :json), params: criteria
      assert_response :unprocessable_entity
      assert_predicate response.parsed_body["filters"], :present?
    end
    get transactions_url(cleared_status: "unclear")
    assert_response :success
  end

  test "the summary refresh skips pagination" do
    Transaction::Page.stub(:new, ->(*) { flunk "summary paginated" }) do
      get transactions_url(q: "Grocery"), headers: { "Turbo-Frame" => "transaction_search_summary" }
      assert_response :success
    end
  end

  test "browsing, invalid dates and lazy pages skip search aggregation" do
    Transaction::SearchSummary.stub(:call, ->(*) { flunk "unexpected summary" }) do
      get transactions_url(from_date: "2025-02-30")
      assert_response :success
      get account_transactions_url(accounts(:asset_account), q: " ")
      assert_response :success
      get transactions_url(q: "Grocery"), headers: { "Turbo-Frame" => "transactions_page_next" }
      assert_response :success
    end
  end

  test "search responds to the results frame and accepts only a string query" do
    get transactions_url(q: "Grocery"), headers: { "Turbo-Frame" => "transactions" }
    assert_response :success
    get transactions_url(q: [ "Grocery" ])
    assert_response :success
  end

  test "date ranges respond to frame requests on both lists, including invalid ranges" do
    headers = { "Turbo-Frame" => "transactions" }
    get transactions_url(period: "last_month"), headers: headers
    assert_response :success
    get account_transactions_url(accounts(:asset_account), q: "Grocery", from_date: "2025-02-30"), headers: headers
    assert_response :success
  end

  test "a later page answers its lazy frame without the layout" do
    cursor = Transaction::Page::Cursor.after(@transaction)
    frame_id = "#{TransactionsController::PAGE_FRAME_PREFIX}#{@transaction.id}"

    Transaction::Page.stub(:size, 1) do
      get transactions_url(cursor.to_params), headers: { "Turbo-Frame" => frame_id }
    end

    assert_response :success
    # Turbo only swaps in a response holding the frame it asked for.
    assert_select "turbo-frame##{frame_id}"
  end

  test "a later page of an account-filtered, show-excluded index answers its frame" do
    account = accounts(:asset_account)
    cursor = Transaction::Page::Cursor.after(@transaction)
    frame_id = "#{TransactionsController::PAGE_FRAME_PREFIX}#{@transaction.id}"

    get account_transactions_url(account, cursor.to_params.merge(show_excluded: 1)), headers: { "Turbo-Frame" => frame_id }

    assert_response :success
    assert_select "turbo-frame##{frame_id}"
  end

  test "a malformed cursor falls back to the first page" do
    get transactions_url(before_at: "yesterday", before_created: "today", before_id: "one")

    assert_response :success
  end

  test "an index longer than one page renders" do
    Transaction::Page.stub(:size, 1) do
      get transactions_url
    end

    assert_response :success
  end

  test "a cursor out of the database's range falls back to the first page" do
    get transactions_url(before_at: "2026-01-01T00:00:00Z", before_created: "2026-01-01T00:00:00Z", before_id: "99999999999999999999")

    assert_response :success
  end

  test "create posts to the counterpart account of the chosen kind" do
    assert_difference("Account.revenue.count", 1) do
      post transactions_url, params: { transaction: {
        src_account_id: accounts(:expense_account).id, dest_account_id: accounts(:asset_account).id,
        counterpart_kind: "revenue", amount: "5.00", transacted_at: Time.current
      } }, as: :turbo_stream
    end

    assert_response :success
    assert Transaction.order(:id).last.src_account.revenue?
  end

  test "a rejected create with a counterpart account to be created renders the form" do
    assert_no_difference([ "Account.count", "Transaction.count" ]) do
      post transactions_url, params: { transaction: {
        src_account_id: accounts(:expense_account).id, dest_account_id: accounts(:asset_account).id,
        counterpart_kind: "revenue", amount: "5.00", transacted_at: ""
      } }, as: :turbo_stream
    end

    assert_response :unprocessable_entity
  end

  test "a create rejected over the counterpart's currency keeps the chosen type" do
    Account.create!(user: @user, currency: currencies(:eur), name: "Expense Account", kind: :revenue)

    post transactions_url, params: { transaction: {
      src_account_id: accounts(:expense_account).id, dest_account_id: accounts(:asset_account).id,
      counterpart_kind: "revenue", amount: "5.00", transacted_at: Time.current
    } }, as: :turbo_stream

    assert_response :unprocessable_entity
    assert_select "select[name='transaction[counterpart_kind]'] option[selected][value=revenue]"
  end

  test "a rejected create does not reveal another user's account name" do
    foreign = accounts(:two)

    { src_account_id: :dest_account_id, dest_account_id: :src_account_id }.each do |foreign_side, own_side|
      post transactions_url, params: { transaction: {
        foreign_side => foreign.id, own_side => accounts(:asset_account).id, amount: "5.00", transacted_at: Time.current
      } }, as: :turbo_stream

      assert_response :unprocessable_entity
      assert_not_includes response.body, foreign.name
    end
  end

  test "index.json returns every transaction, unpaginated" do
    Transaction::Page.stub(:size, 1) do
      get transactions_url(format: :json)
    end

    assert_response :success
    assert_operator response.parsed_body.size, :>, 1
  end

  test "index.json filters by date and rejects invalid dates instead of answering with an empty list" do
    @transaction.update_column(:transacted_at, Time.zone.local(2025, 1, 31, 23, 59))
    transactions(:two).update_column(:transacted_at, Time.zone.local(2025, 2, 1))

    get transactions_url(format: :json, from_date: "2025-01-31", to_date: "2025-01-31")
    assert_response :success
    assert_equal [ @transaction.id ], response.parsed_body.pluck("id")

    get transactions_url(format: :json, from_date: "2025-02-30")
    assert_response :unprocessable_entity
    assert_equal({ "dates" => [ "Enter valid dates in YYYY-MM-DD format." ] }, response.parsed_body)
  end

  test "create on a date-filtered index only inserts a row inside the range" do
    @transaction.update_column(:transacted_at, Time.zone.local(2025, 1, 10))
    attributes = { src_account_id: accounts(:asset_account).id, dest_account_id: accounts(:expense_account).id, amount: "5.00" }

    post transactions_url, params: { from_date: "2025-01-01", to_date: "2025-01-31",
      transaction: attributes.merge(description: "Inside range", transacted_at: "2025-01-31T23:59") }, as: :turbo_stream
    assert_response :success
    assert_includes response.body, %(action="before" target="#{ActionView::RecordIdentifier.dom_id(@transaction)}")

    post transactions_url, params: { from_date: "2025-01-01", to_date: "2025-01-31",
      transaction: attributes.merge(description: "Outside range", transacted_at: "2025-02-01T00:00") }, as: :turbo_stream
    assert_response :success
    assert_equal "Outside range", @user.transactions.order(:id).last.description
    assert_not_includes response.body, %(action="before")
  end

  test "a date update within a date-filtered index anchors to a row inside the range" do
    @transaction.update_column(:transacted_at, Time.zone.local(2025, 1, 20))
    transactions(:two).update_column(:transacted_at, Time.zone.local(2024, 12, 31, 23, 59))

    patch transaction_url(@transaction), params: { from_date: "2025-01-01", to_date: "2025-01-31",
      transaction: { transacted_at: "2025-01-05T12:00" } }, as: :turbo_stream

    assert_response :success
    assert_includes response.body, %(action="remove" target="#{ActionView::RecordIdentifier.dom_id(@transaction)}")
    # The nearest older row is outside the range, so it isn't on the page.
    assert_includes response.body, %(action="before" target="transactions_end")
  end

  test "merge and unmerge on a date-filtered index only insert rows inside the range" do
    withdrawal = Transaction.create!(user: @user, src_account: accounts(:asset_account),
      dest_account: accounts(:expense_account), amount_minor: 1000, currency: currencies(:usd),
      description: "January leg", transacted_at: Time.zone.local(2025, 1, 31, 12))
    deposit = Transaction.create!(user: @user, src_account: accounts(:revenue_account),
      dest_account: accounts(:linked_asset), amount_minor: 1000, currency: currencies(:usd),
      description: "February leg", transacted_at: Time.zone.local(2025, 2, 1, 12))

    post merge_transactions_url, params: { to_date: "2025-01-31", transaction_ids: [ withdrawal.id, deposit.id ],
      description: "February transfer", transacted_at: "2025-02-01T12:00" }, as: :turbo_stream
    assert_response :success
    assert_includes response.body, %(action="remove" target="transaction_#{withdrawal.id}")
    assert_not_includes response.body, %(action="before")

    post unmerge_transaction_url(withdrawal.reload.merged_into, to_date: "2025-01-31"), as: :turbo_stream
    assert_response :success
    assert_equal 1, response.body.scan(%(action="before")).size
  end

  test "an update on the index that moves the row re-inserts it at its new position" do
    patch transaction_url(@transaction), params: { transaction: { transacted_at: 20.years.ago } },
      as: :turbo_stream

    assert_response :success
    assert_includes response.body, %(action="remove" target="#{ActionView::RecordIdentifier.dom_id(@transaction)}")
    assert_includes response.body, %(action="before")
  end

  test "an update on the index that keeps the date replaces the row in place" do
    patch transaction_url(@transaction), params: { transaction: { description: "Renamed in place" } },
      as: :turbo_stream

    assert_response :success
    assert_includes response.body, %(action="replace" target="#{ActionView::RecordIdentifier.dom_id(@transaction)}")
    assert_not_includes response.body, %(action="remove")
  end

  test "an update on an account-filtered index that takes the row out of the list removes it" do
    account = accounts(:asset_account)
    assert_equal account, @transaction.src_account

    patch transaction_url(@transaction), params: { account_id: account.id, transaction: {
      src_account_id: accounts(:linked_asset).id, transacted_at: 20.years.ago
    } }, as: :turbo_stream

    assert_response :success
    assert_includes response.body, %(action="remove" target="#{ActionView::RecordIdentifier.dom_id(@transaction)}")
    assert_not_includes response.body, %(action="before")
    assert_not_includes response.body, %(action="replace")
  end

  test "a date update marked standalone (the transaction's own page) replaces it in place" do
    patch transaction_url(@transaction), params: { standalone: 1, transaction: { transacted_at: 20.years.ago } },
      as: :turbo_stream

    assert_response :success
    assert_includes response.body, %(action="replace" target="#{ActionView::RecordIdentifier.dom_id(@transaction)}")
    assert_not_includes response.body, %(action="remove")
  end

  test "an index date update repositions the row even with no Referer" do
    patch transaction_url(@transaction), params: { transaction: { transacted_at: 20.years.ago } },
      headers: { "Referer" => "" }, as: :turbo_stream

    assert_response :success
    assert_includes response.body, %(action="remove" target="#{ActionView::RecordIdentifier.dom_id(@transaction)}")
  end

  test "should get index scoped to account" do
    account = accounts(:asset_account)
    get account_transactions_url(account)
    assert_response :success
  end

  test "account-scoped index only returns transactions for that account" do
    account = accounts(:asset_account)

    # Create a transaction that does NOT involve the scoped account
    unrelated = Transaction.create!(
      user: @user,
      src_account: accounts(:linked_asset),
      dest_account: accounts(:liability_account),
      description: "Unrelated Transfer",
      amount_minor: 1000,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    get account_transactions_url(account)
    assert_response :success

    # Verify the response contains a transaction that involves this account
    expected_transaction = @user.transactions.find_by(src_account: account) ||
                           @user.transactions.find_by(dest_account: account)
    assert_not_nil expected_transaction, "Expected user to have a transaction involving the account"
    assert_includes response.body, expected_transaction.description
    assert_not_includes response.body, unrelated.description
  end

  test "account-scoped index returns 404 for account not belonging to user" do
    other_user_account = accounts(:two)
    get account_transactions_url(other_user_account)
    assert_response :not_found
  end

  test "should get new" do
    get new_transaction_url

    assert_response :success
  end

  test "should create transaction" do
    assert_difference("Transaction.count") do
      post transactions_url, params: { transaction: {
        transacted_at: @transaction.transacted_at,
        category_id: @transaction.category_id,
        src_account_id: @transaction.src_account_id,
        dest_account_id: @transaction.dest_account_id,
        description: @transaction.description,
        amount_minor: @transaction.amount_minor,
        currency_id: @transaction.currency_id,
        fx_amount_minor: @transaction.fx_amount_minor,
        fx_currency_id: @transaction.fx_currency_id,
        notes: @transaction.notes
      } }, as: :json
    end

    assert_response :created
  end

  test "should get edit" do
    get edit_transaction_url(@transaction)

    assert_response :success
  end

  test "should update transaction" do
    patch transaction_url(@transaction), params: { transaction: {
      transacted_at: @transaction.transacted_at,
      category_id: @transaction.category_id,
      src_account_id: @transaction.src_account_id,
      dest_account_id: @transaction.dest_account_id,
      description: @transaction.description,
      amount_minor: @transaction.amount_minor,
      currency_id: @transaction.currency_id,
      fx_amount_minor: @transaction.fx_amount_minor,
      fx_currency_id: @transaction.fx_currency_id,
      notes: @transaction.notes
    } }, as: :json
    assert_response :ok
  end

  test "should destroy transaction" do
    assert_difference("Transaction.count", -1) do
      delete transaction_url(@transaction), as: :json
    end

    assert_response :no_content
  end

  test "should create transaction with turbo_stream" do
    assert_difference("Transaction.count") do
      post transactions_url, params: { transaction: {
        transacted_at: @transaction.transacted_at,
        src_account_id: @transaction.src_account_id,
        dest_account_id: @transaction.dest_account_id,
        description: "New transaction",
        amount: "50.00"
      } }, as: :turbo_stream
    end

    assert_response :success
  end

  test "create stores a minor amount posted as a long form param exactly" do
    assert_difference("Transaction.count") do
      post transactions_url, params: { transaction: {
        transacted_at: Time.current,
        src_account_id: accounts(:asset_account).id,
        dest_account_id: accounts(:expense_account).id,
        description: "Large amount",
        amount_minor: "1000000000000000000000"
      } }, as: :turbo_stream
    end

    assert_response :success
    assert_equal 10**21, Transaction.order(:id).last.amount_minor
  end

  test "create rejects a non-integer minor amount param as unprocessable" do
    assert_no_difference("Transaction.count") do
      post transactions_url, params: { transaction: {
        transacted_at: Time.current,
        src_account_id: accounts(:asset_account).id,
        dest_account_id: accounts(:expense_account).id,
        description: "Fractional minor amount",
        amount_minor: "12.5"
      } }, as: :turbo_stream
    end

    assert_response :unprocessable_entity
  end

  test "create anchors the new row to the newest transaction on the unfiltered index" do
    # asset_account -> expense_account, 2 days ago; the newest row user one owns.
    newest = transactions(:one)

    post transactions_url, params: { transaction: {
      transacted_at: Time.current,
      src_account_id: accounts(:asset_account).id,
      dest_account_id: accounts(:expense_account).id,
      description: "Unfiltered create",
      amount: "10.00"
    } }, as: :turbo_stream

    assert_response :success
    assert_includes response.body, %(action="before" target="#{ActionView::RecordIdentifier.dom_id(newest)}")
  end

  test "create on an account-filtered index anchors to a row in that account's list" do
    account = accounts(:asset_account)
    # Newer than every row in the account's list, but touching neither of its
    # sides — the anchor the unfiltered query would have picked.
    unrelated = Transaction.create!(user: @user, src_account: accounts(:liability_account),
                                    dest_account: accounts(:expense_account), amount_minor: 100,
                                    currency: currencies(:usd), description: "Unrelated row",
                                    transacted_at: 1.day.ago)

    post transactions_url, params: { account_id: account.id, transaction: {
      transacted_at: Time.current,
      src_account_id: account.id,
      dest_account_id: accounts(:expense_account).id,
      description: "Filtered create",
      amount: "25.00"
    } }, as: :turbo_stream

    assert_response :success
    assert_includes response.body, %(action="before" target="#{ActionView::RecordIdentifier.dom_id(transactions(:one))}")
    assert_not_includes response.body, ActionView::RecordIdentifier.dom_id(unrelated)
  end

  test "create on an account-filtered index with an empty list inserts the row at the end of the list" do
    account = accounts(:liability_account)
    assert_empty @user.transactions.where(src_account: account).or(@user.transactions.where(dest_account: account))

    post transactions_url, params: { account_id: account.id, transaction: {
      transacted_at: Time.current,
      src_account_id: account.id,
      dest_account_id: accounts(:expense_account).id,
      description: "First row for this account",
      amount: "25.00"
    } }, as: :turbo_stream

    assert_response :success
    assert_includes response.body, %(action="before" target="transactions_end")
    assert_includes response.body, "First row for this account"
  end

  test "create on an account-filtered index emits no row for a transaction outside the filter" do
    post transactions_url, params: { account_id: accounts(:liability_account).id, transaction: {
      transacted_at: Time.current,
      src_account_id: accounts(:asset_account).id,
      dest_account_id: accounts(:expense_account).id,
      description: "Belongs to another account",
      amount: "25.00"
    } }, as: :turbo_stream

    assert_response :success
    # The form is still reset, but nothing is inserted into the filtered list.
    assert_includes response.body, %(action="replace" target="new_transaction")
    assert_not_includes response.body, "Belongs to another account"
    assert_not_includes response.body, %(action="before")
    assert_not_includes response.body, %(action="append")
  end

  test "create inserts a transaction older than every row before the end-of-list marker" do
    post transactions_url, params: { transaction: {
      transacted_at: 10.days.ago,
      src_account_id: accounts(:asset_account).id,
      dest_account_id: accounts(:expense_account).id,
      description: "Backdated create",
      amount: "25.00"
    } }, as: :turbo_stream

    assert_response :success
    # Turbo drops this stream unless the last page is loaded, so the row then
    # arrives with its page instead of appearing twice.
    assert_includes response.body, %(action="before" target="transactions_end")
    assert_not_includes response.body, %(action="append")
  end

  test "account-filtered index keeps the filter on each row's lazy edit frame" do
    account = accounts(:asset_account)

    get account_transactions_url(account)

    assert_response :success
    assert_includes response.body, edit_transaction_path(transactions(:one), account_id: account.id)
  end

  test "edit renders the form with the account filter" do
    account = accounts(:asset_account)

    get edit_transaction_url(@transaction, account_id: account.id)

    assert_response :success
    assert_select "input[type=hidden][name=?][value=?]", "account_id", account.id.to_s
  end

  test "update on an account-filtered index keeps the filter on the row's action links" do
    _withdrawal, _deposit, merged, _unrelated = merged_pair_for_unmerge
    account = accounts(:asset_account)

    patch transaction_url(merged), params: {
      account_id: account.id,
      transaction: { description: "Renamed transfer" }
    }, as: :turbo_stream

    assert_response :success
    assert_includes response.body, unmerge_transaction_path(merged, account_id: account.id)
  end

  test "create rejects an account_id belonging to another user" do
    assert_no_difference("Transaction.count") do
      post transactions_url, params: { account_id: accounts(:two).id, transaction: {
        transacted_at: Time.current,
        src_account_id: accounts(:asset_account).id,
        dest_account_id: accounts(:expense_account).id,
        description: "Foreign account filter",
        amount: "25.00"
      } }, as: :turbo_stream
    end

    assert_response :not_found
  end

  test "merge rejects an account_id belonging to another user" do
    post merge_transactions_url, params: {
      account_id: accounts(:two).id,
      transaction_ids: [ transactions(:one).id, transactions(:two).id ]
    }, as: :turbo_stream

    assert_response :not_found
  end

  test "unmerge rejects an account_id belonging to another user" do
    post unmerge_transaction_url(@transaction), params: { account_id: accounts(:two).id }, as: :turbo_stream

    assert_response :not_found
  end

  test "should update transaction with turbo_stream" do
    patch transaction_url(@transaction), params: { transaction: {
      description: "Updated description",
      amount: "100.00"
    } }, as: :turbo_stream

    assert_response :success
    @transaction.reload
    assert_equal "Updated description", @transaction.description
  end

  # The Cleared cell toggles with a PATCH carrying only `cleared`.
  test "cleared toggle unclears and clears a transaction" do
    original_description = @transaction.description

    patch transaction_url(@transaction), params: { transaction: { cleared: "0" } }, as: :turbo_stream

    assert_response :success
    assert_nil @transaction.reload.cleared_at

    patch transaction_url(@transaction), params: { transaction: { cleared: "1" } }, as: :turbo_stream

    assert_response :success
    assert_not_nil @transaction.reload.cleared_at
    assert_equal original_description, @transaction.description
  end

  test "should destroy transaction with turbo_stream" do
    assert_difference("Transaction.count", -1) do
      delete transaction_url(@transaction), as: :turbo_stream
    end

    assert_response :success
  end

  test "should create transaction with category_id for existing category" do
    existing_category = categories(:one)

    assert_difference("Transaction.count", 1) do
      assert_no_difference("Category.count") do
        post transactions_url, params: { transaction: {
          transacted_at: @transaction.transacted_at,
          src_account_id: @transaction.src_account_id,
          dest_account_id: @transaction.dest_account_id,
          description: "Test transaction",
          amount: "25.50",
          category_id: existing_category.id
        } }, as: :json
      end
    end

    assert_equal existing_category.id, Transaction.last.category_id
  end

  test "should update transaction with category_id for existing category" do
    original_category = categories(:one)
    new_category = categories(:two)
    @transaction.update!(category: original_category)

    patch transaction_url(@transaction), params: { transaction: {
      category_id: new_category.id
    } }, as: :json

    @transaction.reload
    assert_equal new_category.id, @transaction.category_id
  end

  test "should clear category when category_id is blank" do
    @transaction.update!(category: categories(:one))

    patch transaction_url(@transaction), params: { transaction: {
      category_id: ""
    } }, as: :json

    @transaction.reload
    assert_nil @transaction.category_id
  end

  test "should handle invalid amount gracefully" do
    assert_no_difference("Transaction.count") do
      post transactions_url, params: { transaction: {
        transacted_at: @transaction.transacted_at,
        src_account_id: @transaction.src_account_id,
        dest_account_id: @transaction.dest_account_id,
        description: "Test transaction",
        amount: "not a number"
      } }, as: :json
    end

    assert_response :unprocessable_entity
  end

  test "should handle invalid amount on update" do
    original_amount = @transaction.amount_minor

    patch transaction_url(@transaction), params: { transaction: {
      amount: "invalid"
    } }, as: :json

    assert_response :unprocessable_entity
    @transaction.reload
    # Original amount is preserved when invalid input provided
    assert_equal original_amount, @transaction.amount_minor
  end

  test "should handle validation errors with turbo_stream on create" do
    post transactions_url, params: { transaction: {
      description: "Invalid transaction"
      # Missing required fields
    } }, as: :turbo_stream

    assert_response :unprocessable_entity
  end

  test "should handle validation errors with turbo_stream on update" do
    patch transaction_url(@transaction), params: { transaction: {
      src_account_id: nil # Make it invalid
    } }, as: :turbo_stream

    assert_response :unprocessable_entity
  end

  test "index excludes merged transactions" do
    currency = currencies(:usd)
    bank_a = accounts(:asset_account)
    bank_b = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Merge Test Expense", kind: :expense, currency: currency)
    revenue = Account.create!(user: @user, name: "Merge Test Revenue", kind: :revenue, currency: currency)

    withdrawal = Transaction.create!(user: @user, src_account: bank_a, dest_account: expense,
                                     amount_minor: 300, currency: currency, description: "Hidden after merge",
                                     transacted_at: Time.current)
    deposit = Transaction.create!(user: @user, src_account: revenue, dest_account: bank_b,
                                  amount_minor: 300, currency: currency, description: "Hidden after merge",
                                  transacted_at: Time.current)

    merger = Transaction::Merge.new(withdrawal, deposit, user: @user)
    merger.call

    get transactions_url
    assert_response :success

    # Merged originals should not appear (they have amount 0 and are hidden)
    # The new transfer should appear
    assert_includes response.body, merger.merged_transaction.description
  end

  test "merge with turbo_stream creates transfer and removes originals" do
    currency = currencies(:usd)
    bank_a = accounts(:asset_account)
    bank_b = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Merge Expense", kind: :expense, currency: currency)
    revenue = Account.create!(user: @user, name: "Merge Revenue", kind: :revenue, currency: currency)

    withdrawal = Transaction.create!(user: @user, src_account: bank_a, dest_account: expense,
                                     amount_minor: 1000, currency: currency, description: "Test merge",
                                     transacted_at: Time.current)
    deposit = Transaction.create!(user: @user, src_account: revenue, dest_account: bank_b,
                                  amount_minor: 1000, currency: currency, description: "Test merge",
                                  transacted_at: Time.current)

    assert_difference("Transaction.count", 1) do  # +1 new, 0 destroyed (soft-delete)
      post merge_transactions_url, params: {
        transaction_ids: [ withdrawal.id, deposit.id ],
        description: "Merged transfer"
      }, as: :turbo_stream
    end

    assert_response :success

    withdrawal.reload
    deposit.reload
    assert_not_nil withdrawal.merged_into_id
    assert_not_nil deposit.merged_into_id
    assert_equal withdrawal.merged_into_id, deposit.merged_into_id
  end

  test "merge with invalid pair returns error" do
    # Both transactions have balance-sheet src — no valid merge possible
    t1 = Transaction.create!(user: @user, src_account: accounts(:asset_account),
                             dest_account: accounts(:expense_account), amount_minor: 100,
                             currency: currencies(:usd), transacted_at: Time.current,
                             description: "A")
    t2 = Transaction.create!(user: @user, src_account: accounts(:linked_asset),
                             dest_account: accounts(:expense_account), amount_minor: 200,
                             currency: currencies(:usd), transacted_at: Time.current,
                             description: "B")

    post merge_transactions_url, params: {
      transaction_ids: [ t1.id, t2.id ]
    }, as: :turbo_stream

    assert_response :unprocessable_entity
  end

  test "merge rejects other user's transactions" do
    other_user_tx = transactions(:opening_balance_revenue)
    post merge_transactions_url, params: {
      transaction_ids: [ other_user_tx.id, @transaction.id ]
    }, as: :turbo_stream

    assert_response :not_found
  end

  test "unmerge restores original transactions via turbo_stream" do
    currency = currencies(:usd)
    bank_a = accounts(:asset_account)
    bank_b = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Unmerge Expense", kind: :expense, currency: currency)
    revenue = Account.create!(user: @user, name: "Unmerge Revenue", kind: :revenue, currency: currency)

    withdrawal = Transaction.create!(user: @user, src_account: bank_a, dest_account: expense,
                                     amount_minor: 500, currency: currency, description: "Unmerge test",
                                     transacted_at: Time.current)
    deposit = Transaction.create!(user: @user, src_account: revenue, dest_account: bank_b,
                                  amount_minor: 500, currency: currency, description: "Unmerge test",
                                  transacted_at: Time.current)

    merger = Transaction::Merge.new(withdrawal, deposit, user: @user)
    merger.call
    merged = merger.merged_transaction

    assert_difference("Transaction.count", -1) do
      post unmerge_transaction_url(merged), as: :turbo_stream
    end

    assert_response :success

    withdrawal.reload
    deposit.reload
    assert_nil withdrawal.merged_into_id
    assert_nil deposit.merged_into_id
    assert_equal 500, withdrawal.amount_minor
    assert_equal 500, deposit.amount_minor
  end

  test "merge on an account-filtered index anchors to a row in that account's list" do
    currency = currencies(:usd)
    bank = accounts(:asset_account)
    other_bank = accounts(:linked_asset)
    # Newer than every row in the account's list, but touching neither of its
    # sides — the anchor the unfiltered query would have picked.
    unrelated = Transaction.create!(user: @user, src_account: accounts(:liability_account),
                                    dest_account: accounts(:expense_account), amount_minor: 100,
                                    currency: currency, description: "Unrelated row",
                                    transacted_at: 1.day.ago)
    withdrawal = Transaction.create!(user: @user, src_account: bank, dest_account: accounts(:expense_account),
                                     amount_minor: 1000, currency: currency, description: "Filtered merge",
                                     transacted_at: Time.current)
    deposit = Transaction.create!(user: @user, src_account: accounts(:revenue_account), dest_account: other_bank,
                                  amount_minor: 1000, currency: currency, description: "Filtered merge",
                                  transacted_at: Time.current)

    post merge_transactions_url, params: {
      account_id: bank.id,
      transaction_ids: [ withdrawal.id, deposit.id ],
      description: "Merged transfer"
    }, as: :turbo_stream

    assert_response :success
    assert_includes response.body, %(action="before" target="#{ActionView::RecordIdentifier.dom_id(transactions(:one))}")
    assert_not_includes response.body, %(target="#{ActionView::RecordIdentifier.dom_id(unrelated)}")
  end

  test "merge on an account-filtered index emits no row for a transfer outside the filter" do
    currency = currencies(:usd)
    withdrawal = Transaction.create!(user: @user, src_account: accounts(:asset_account),
                                     dest_account: accounts(:expense_account), amount_minor: 1000,
                                     currency: currency, description: "Offscreen merge",
                                     transacted_at: Time.current)
    deposit = Transaction.create!(user: @user, src_account: accounts(:revenue_account),
                                  dest_account: accounts(:linked_asset), amount_minor: 1000,
                                  currency: currency, description: "Offscreen merge",
                                  transacted_at: Time.current)

    post merge_transactions_url, params: {
      account_id: accounts(:liability_account).id,
      transaction_ids: [ withdrawal.id, deposit.id ],
      description: "Merged offscreen transfer"
    }, as: :turbo_stream

    assert_response :success
    # The originals are still removed from the list; nothing takes their place.
    assert_includes response.body, %(action="remove" target="transaction_#{withdrawal.id}")
    assert_not_includes response.body, "Merged offscreen transfer"
    assert_not_includes response.body, %(action="before")
    assert_not_includes response.body, %(action="append")
  end

  test "unmerge on an account-filtered index restores only the legs in that account's list" do
    withdrawal, deposit, merged, unrelated = merged_pair_for_unmerge

    post unmerge_transaction_url(merged), params: { account_id: accounts(:asset_account).id }, as: :turbo_stream

    assert_response :success
    assert_includes response.body, "Unmerge withdrawal leg"
    assert_not_includes response.body, "Unmerge deposit leg"
    assert_not_includes response.body, ActionView::RecordIdentifier.dom_id(deposit)
    # Anchored to the row below it in the account's list, never to a
    # transaction that belongs to a different account.
    assert_not_includes response.body, %(action="after")
    assert_not_includes response.body, %(target="#{ActionView::RecordIdentifier.dom_id(unrelated)}")
    assert_nil withdrawal.reload.merged_into_id
  end

  test "unmerge on the unfiltered index restores both legs, oldest first" do
    withdrawal, deposit, merged, _unrelated = merged_pair_for_unmerge

    post unmerge_transaction_url(merged), as: :turbo_stream

    assert_response :success
    withdrawal_index = response.body.index("Unmerge withdrawal leg")
    deposit_index = response.body.index("Unmerge deposit leg")
    assert withdrawal_index
    assert deposit_index
    # Same date, so the deposit (created later) sorts directly above the
    # withdrawal and is anchored to it, which must therefore be inserted first.
    assert_operator withdrawal_index, :<, deposit_index
    assert_includes response.body, %(action="before" target="#{ActionView::RecordIdentifier.dom_id(withdrawal)}")
    assert_not_includes response.body, %(target="#{ActionView::RecordIdentifier.dom_id(deposit)}")
  end

  test "unmerge on non-merged transaction returns error" do
    post unmerge_transaction_url(@transaction), as: :turbo_stream
    assert_response :unprocessable_entity
  end

  test "exclude removes transaction from index via turbo_stream" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Exclude Ctrl Expense", kind: :expense, currency: currency)

    imported = create_sourced_transaction(
      user: @user, src_account: bank, dest_account: expense,
      amount_minor: 500, currency: currency, description: "Exclude me",
      transacted_at: Time.current, sourceable: simplefin_transactions(:transaction_one)
    )

    post exclude_transaction_url(imported), as: :turbo_stream
    assert_response :success

    imported.reload
    assert imported.excluded?
  end

  test "unexclude removes transaction from excluded list via turbo_stream" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Unexclude Ctrl Expense", kind: :expense, currency: currency)

    imported = create_sourced_transaction(
      user: @user, src_account: bank, dest_account: expense,
      amount_minor: 500, currency: currency, description: "Restore me",
      transacted_at: Time.current, sourceable: simplefin_transactions(:transaction_two)
    )
    Transaction::Exclude.new(imported, user: @user).call

    post unexclude_transaction_url(imported), as: :turbo_stream
    assert_response :success

    imported.reload
    assert_not imported.excluded?
  end

  test "restoring on the transaction's own page keeps the re-rendered row marked standalone" do
    currency = currencies(:usd)
    expense = Account.create!(user: @user, name: "Standalone Restore Expense", kind: :expense, currency: currency)
    imported = create_sourced_transaction(
      user: @user, src_account: accounts(:linked_asset), dest_account: expense,
      amount_minor: 500, currency: currency, description: "Restore standalone",
      transacted_at: Time.current, sourceable: simplefin_transactions(:transaction_two)
    )
    Transaction::Exclude.new(imported, user: @user).call

    post unexclude_transaction_url(imported, standalone: 1), as: :turbo_stream

    assert_response :success
    # Later edits of the replaced row must still replace it in place.
    assert_includes response.body, edit_transaction_path(imported, standalone: 1)
  end

  test "index hides excluded transactions by default" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Hidden Expense", kind: :expense, currency: currency)

    imported = Transaction.create!(
      user: @user, src_account: bank, dest_account: expense,
      amount_minor: 500, currency: currency, description: "This should be hidden",
      transacted_at: Time.current
    )
    Transaction::Exclude.new(imported, user: @user).call

    get transactions_url
    assert_response :success
    assert_not_includes response.body, "This should be hidden"
  end

  test "index shows excluded transactions with show_excluded param" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Excluded Indicator Expense", kind: :expense, currency: currency)

    imported = Transaction.create!(
      user: @user, src_account: bank, dest_account: expense,
      amount_minor: 500, currency: currency, description: "Excluded but visible",
      transacted_at: Time.current
    )
    Transaction::Exclude.new(imported, user: @user).call

    get transactions_url(show_excluded: 1)
    assert_response :success
    assert_includes response.body, "Excluded but visible"
    assert_includes response.body, "excluded-badge"
  end

  test "account-scoped index hides excluded by default" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Scoped Hidden Expense", kind: :expense, currency: currency)

    imported = Transaction.create!(
      user: @user, src_account: bank, dest_account: expense,
      amount_minor: 500, currency: currency, description: "Scoped hidden txn",
      transacted_at: Time.current
    )
    Transaction::Exclude.new(imported, user: @user).call

    get account_transactions_url(bank)
    assert_response :success
    assert_not_includes response.body, "Scoped hidden txn"
  end

  test "account-scoped index shows excluded with show_excluded param" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Scoped Excluded Expense", kind: :expense, currency: currency)

    imported = Transaction.create!(
      user: @user, src_account: bank, dest_account: expense,
      amount_minor: 500, currency: currency, description: "Scoped excluded txn",
      transacted_at: Time.current
    )
    Transaction::Exclude.new(imported, user: @user).call

    get account_transactions_url(bank, show_excluded: 1)
    assert_response :success
    assert_includes response.body, "Scoped excluded txn"
    assert_includes response.body, "excluded-badge"
  end

  test "exclude handles malformed referer gracefully" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Bad Referer Expense", kind: :expense, currency: currency)

    imported = create_sourced_transaction(
      user: @user, src_account: bank, dest_account: expense,
      amount_minor: 500, currency: currency, description: "Bad referer",
      transacted_at: Time.current, sourceable: simplefin_transactions(:transaction_one)
    )

    post exclude_transaction_url(imported), as: :turbo_stream,
      headers: { "HTTP_REFERER" => "http://[invalid" }
    assert_response :success

    imported.reload
    assert imported.excluded?
  end

  test "exclude replaces in-place when show_excluded is active" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Replace Exclude Expense", kind: :expense, currency: currency)

    imported = create_sourced_transaction(
      user: @user, src_account: bank, dest_account: expense,
      amount_minor: 500, currency: currency, description: "Replace in place",
      transacted_at: Time.current, sourceable: simplefin_transactions(:transaction_one)
    )

    post exclude_transaction_url(imported), as: :turbo_stream,
      headers: { "HTTP_REFERER" => transactions_url(show_excluded: 1) }
    assert_response :success
    assert_includes response.body, "replace"

    imported.reload
    assert imported.excluded?
  end

  test "exclude on already excluded transaction returns error" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Double Exclude Expense", kind: :expense, currency: currency)

    imported = create_sourced_transaction(
      user: @user, src_account: bank, dest_account: expense,
      amount_minor: 500, currency: currency, description: "Already excluded",
      transacted_at: Time.current, sourceable: simplefin_transactions(:transaction_one)
    )
    Transaction::Exclude.new(imported, user: @user).call

    post exclude_transaction_url(imported), as: :turbo_stream
    assert_response :unprocessable_entity
  end

  test "unexclude on non-excluded transaction returns error" do
    post unexclude_transaction_url(@transaction), as: :turbo_stream
    assert_response :unprocessable_entity
  end

  test "merge with wrong number of transaction IDs returns error" do
    post merge_transactions_url, params: {
      transaction_ids: [ @transaction.id ]
    }, as: :turbo_stream

    assert_response :unprocessable_entity
  end

  test "deduplicate keeps the chosen survivor and removes the duplicate" do
    currency = currencies(:usd)
    bank = Account.create!(user: @user, name: "Dedupe Ctrl Bank", kind: :asset, currency: currency)
    expense_a = Account.create!(user: @user, name: "Dedupe Ctrl Expense A", kind: :expense, currency: currency)
    expense_b = Account.create!(user: @user, name: "Dedupe Ctrl Expense B", kind: :expense, currency: currency)

    keep = Transaction.create!(user: @user, src_account: bank, dest_account: expense_a,
                               amount_minor: 500, currency: currency, description: "Keep me",
                               transacted_at: Time.current)
    dup = Transaction.create!(user: @user, src_account: bank, dest_account: expense_b,
                              amount_minor: 500, currency: currency, description: "Duplicate",
                              transacted_at: Time.current)

    assert_difference("Transaction.count", -1) do
      post deduplicate_transactions_url, params: {
        transaction_ids: [ keep.id, dup.id ], survivor_id: keep.id
      }, as: :turbo_stream
    end

    assert_response :success
    assert Transaction.exists?(keep.id)
    assert_not Transaction.exists?(dup.id)
  end

  test "deduplicate with a survivor_id outside the selection returns error" do
    currency = currencies(:usd)
    bank = Account.create!(user: @user, name: "Dedupe Bad Survivor Bank", kind: :asset, currency: currency)
    expense = Account.create!(user: @user, name: "Dedupe Bad Survivor Expense", kind: :expense, currency: currency)

    a = Transaction.create!(user: @user, src_account: bank, dest_account: expense,
                            amount_minor: 500, currency: currency, description: "A", transacted_at: Time.current)
    b = Transaction.create!(user: @user, src_account: bank, dest_account: expense,
                            amount_minor: 500, currency: currency, description: "B", transacted_at: Time.current)

    post deduplicate_transactions_url, params: {
      transaction_ids: [ a.id, b.id ], survivor_id: @transaction.id
    }, as: :turbo_stream

    assert_response :unprocessable_entity
  end

  test "deduplicate with fewer than two transaction IDs returns error" do
    post deduplicate_transactions_url, params: {
      transaction_ids: [ @transaction.id ]
    }, as: :turbo_stream

    assert_response :unprocessable_entity
  end

  test "deduplicate with an invalid selection returns error" do
    currency = currencies(:usd)
    a = Transaction.create!(user: @user, src_account: accounts(:asset_account),
                            dest_account: accounts(:expense_account), amount_minor: 100,
                            currency: currency, transacted_at: Time.current, description: "A")
    b = Transaction.create!(user: @user, src_account: accounts(:asset_account),
                            dest_account: accounts(:expense_account), amount_minor: 200,
                            currency: currency, transacted_at: Time.current, description: "B")

    post deduplicate_transactions_url, params: {
      transaction_ids: [ a.id, b.id ]
    }, as: :turbo_stream

    assert_response :unprocessable_entity
  end

  test "deduplicate rejects another user's transactions" do
    other_user_tx = transactions(:opening_balance_revenue)
    post deduplicate_transactions_url, params: {
      transaction_ids: [ other_user_tx.id, @transaction.id ]
    }, as: :turbo_stream

    assert_response :not_found
  end

  test "deduplicate broadcasts sidebar replaces for the affected accounts" do
    currency = currencies(:usd)
    bank = Account.create!(user: @user, name: "Dedupe Broadcast Bank", kind: :asset, currency: currency)
    expense_a = Account.create!(user: @user, name: "Dedupe Broadcast Expense A", kind: :expense, currency: currency)
    expense_b = Account.create!(user: @user, name: "Dedupe Broadcast Expense B", kind: :expense, currency: currency)

    keep = Transaction.create!(user: @user, src_account: bank, dest_account: expense_a,
                               amount_minor: 500, currency: currency, description: "Keep", transacted_at: Time.current)
    dup = Transaction.create!(user: @user, src_account: bank, dest_account: expense_b,
                              amount_minor: 500, currency: currency, description: "Dup", transacted_at: Time.current)

    streams = capture_turbo_stream_broadcasts([ @user, :sidebar ]) do
      post deduplicate_transactions_url, params: {
        transaction_ids: [ keep.id, dup.id ], survivor_id: keep.id
      }, as: :turbo_stream
    end

    targets = streams.map { |s| s["target"] }
    # Destroying the duplicate reverses its posting, touching the bank and the
    # duplicate's expense account; only the bank is listed in the sidebar.
    assert_includes targets, ActionView::RecordIdentifier.dom_id(bank, :sidebar_link)
    refute_includes targets, ActionView::RecordIdentifier.dom_id(expense_b, :sidebar_link)
  end

  test "create broadcasts sidebar replaces for affected accounts" do
    assert_turbo_stream_broadcasts([ @user, :sidebar ], count: 1) do
      post transactions_url, params: { transaction: {
        transacted_at: Time.current,
        src_account_id: accounts(:asset_account).id,
        dest_account_id: accounts(:expense_account).id,
        description: "Broadcast test",
        amount: "10.00"
      } }, as: :turbo_stream
    end
  end

  test "update broadcasts sidebar replaces for affected accounts" do
    streams = capture_turbo_stream_broadcasts([ @user, :sidebar ]) do
      patch transaction_url(@transaction), params: { transaction: { description: "Updated" } }, as: :turbo_stream
    end
    targets = streams.map { |s| s["target"] }
    assert_equal [ ActionView::RecordIdentifier.dom_id(@transaction.src_account, :sidebar_link) ], targets
  end

  test "destroy broadcasts sidebar replaces for affected accounts" do
    src_id = ActionView::RecordIdentifier.dom_id(@transaction.src_account, :sidebar_link)

    streams = capture_turbo_stream_broadcasts([ @user, :sidebar ]) do
      delete transaction_url(@transaction), as: :turbo_stream
    end

    assert_equal [ src_id ], streams.map { |s| s["target"] }
  end

  test "merge broadcasts sidebar replaces for affected accounts" do
    currency = currencies(:usd)
    bank_a = accounts(:asset_account)
    bank_b = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "MergeBroadcast Expense", kind: :expense, currency: currency)
    revenue = Account.create!(user: @user, name: "MergeBroadcast Revenue", kind: :revenue, currency: currency)
    withdrawal = Transaction.create!(user: @user, src_account: bank_a, dest_account: expense,
                                     amount_minor: 700, currency: currency, description: "Merge me",
                                     transacted_at: Time.current)
    deposit = Transaction.create!(user: @user, src_account: revenue, dest_account: bank_b,
                                  amount_minor: 700, currency: currency, description: "Merge me",
                                  transacted_at: Time.current)

    assert_turbo_stream_broadcasts([ @user, :sidebar ]) do
      post merge_transactions_url, params: {
        transaction_ids: [ withdrawal.id, deposit.id ],
        description: "Transfer", transacted_at: Time.current
      }, as: :turbo_stream
    end
  end

  test "unmerge broadcasts sidebar replaces for affected accounts" do
    currency = currencies(:usd)
    bank_a = accounts(:asset_account)
    bank_b = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "UnmergeBroadcast Expense", kind: :expense, currency: currency)
    revenue = Account.create!(user: @user, name: "UnmergeBroadcast Revenue", kind: :revenue, currency: currency)
    withdrawal = Transaction.create!(user: @user, src_account: bank_a, dest_account: expense,
                                     amount_minor: 800, currency: currency, description: "Unmerge target",
                                     transacted_at: Time.current)
    deposit = Transaction.create!(user: @user, src_account: revenue, dest_account: bank_b,
                                  amount_minor: 800, currency: currency, description: "Unmerge target",
                                  transacted_at: Time.current)
    merger = Transaction::Merge.new(withdrawal, deposit, user: @user)
    assert merger.call

    assert_turbo_stream_broadcasts([ @user, :sidebar ]) do
      post unmerge_transaction_url(merger.merged_transaction), as: :turbo_stream
    end
  end

  test "exclude broadcasts sidebar replaces for affected accounts" do
    streams = capture_turbo_stream_broadcasts([ @user, :sidebar ]) do
      post exclude_transaction_url(@transaction), as: :turbo_stream
    end
    targets = streams.map { |s| s["target"] }
    assert_equal [ ActionView::RecordIdentifier.dom_id(@transaction.src_account, :sidebar_link) ], targets
  end

  test "unexclude broadcasts sidebar replaces for affected accounts" do
    Transaction::Exclude.new(@transaction, user: @user).call

    assert_turbo_stream_broadcasts([ @user, :sidebar ]) do
      post unexclude_transaction_url(@transaction), as: :turbo_stream
    end
  end

  # --- Bulk operations ------------------------------------------------------

  test "bulk_destroy removes multiple transactions via turbo_stream" do
    currency = currencies(:usd)
    bank = accounts(:asset_account)
    expense = accounts(:expense_account)
    first = Transaction.create!(user: @user, src_account: bank, dest_account: expense,
                                amount_minor: 100, currency: currency, description: "Bulk delete 1",
                                transacted_at: 2.days.ago)
    second = Transaction.create!(user: @user, src_account: bank, dest_account: expense,
                                 amount_minor: 200, currency: currency, description: "Bulk delete 2",
                                 transacted_at: 2.days.ago)

    assert_difference("Transaction.count", -2) do
      delete bulk_destroy_transactions_url, params: {
        transaction_ids: [ first.id, second.id ]
      }, as: :turbo_stream
    end

    assert_response :success
    assert_includes response.body, "transaction_#{first.id}"
    assert_includes response.body, "transaction_#{second.id}"
  end

  test "bulk_destroy ignores ids that do not belong to the current user" do
    currency = currencies(:usd)
    bank = accounts(:asset_account)
    expense = accounts(:expense_account)
    mine = Transaction.create!(user: @user, src_account: bank, dest_account: expense,
                               amount_minor: 100, currency: currency, description: "Mine to delete",
                               transacted_at: 2.days.ago)
    others = transactions(:opening_balance_revenue) # belongs to users(:two)

    assert_difference("Transaction.count", -1) do
      delete bulk_destroy_transactions_url, params: {
        transaction_ids: [ mine.id, others.id ]
      }, as: :turbo_stream
    end

    assert_response :success
    assert Transaction.exists?(others.id), "another user's transaction must not be destroyed"
  end

  test "bulk_exclude excludes multiple transactions and removes them via turbo_stream" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Bulk Exclude Expense", kind: :expense, currency: currency)
    first = create_sourced_transaction(user: @user, src_account: bank, dest_account: expense,
                                       amount_minor: 100, currency: currency, description: "Bulk exclude 1",
                                       transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_one))
    second = create_sourced_transaction(user: @user, src_account: bank, dest_account: expense,
                                        amount_minor: 200, currency: currency, description: "Bulk exclude 2",
                                        transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_two))

    post bulk_exclude_transactions_url, params: {
      transaction_ids: [ first.id, second.id ]
    }, as: :turbo_stream

    assert_response :success
    assert first.reload.excluded?
    assert second.reload.excluded?
    assert_includes response.body, "transaction_#{first.id}"
  end

  test "bulk_exclude replaces rows in place when show_excluded is active" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Bulk Exclude Shown Expense", kind: :expense, currency: currency)
    transaction = create_sourced_transaction(user: @user, src_account: bank, dest_account: expense,
                                             amount_minor: 100, currency: currency, description: "Bulk exclude shown",
                                             transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_one))

    post bulk_exclude_transactions_url, params: { transaction_ids: [ transaction.id ] },
      as: :turbo_stream, headers: { "HTTP_REFERER" => transactions_url(show_excluded: 1) }

    assert_response :success
    assert_includes response.body, "action=\"replace\""
    assert transaction.reload.excluded?
  end

  test "bulk_exclude reports an error for an ineligible transaction" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Bulk Exclude Mixed Expense", kind: :expense, currency: currency)
    eligible = create_sourced_transaction(user: @user, src_account: bank, dest_account: expense,
                                          amount_minor: 100, currency: currency, description: "Eligible",
                                          transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_one))
    # An opening balance transaction is rejected by Transaction::Exclude.
    ineligible = create_sourced_transaction(user: @user, src_account: bank, dest_account: expense,
                                            amount_minor: 200, currency: currency, description: "Opening ineligible",
                                            transacted_at: 2.days.ago, sourceable: simplefin_transactions(:transaction_two))
    ineligible.update_columns(opening_balance: true)

    post bulk_exclude_transactions_url, params: {
      transaction_ids: [ eligible.id, ineligible.id ]
    }, as: :turbo_stream

    assert_response :success
    assert eligible.reload.excluded?
    assert_not ineligible.reload.excluded?
    assert_includes response.body, "exclude_error"
  end

  test "bulk_unexclude restores multiple excluded transactions via turbo_stream" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Bulk Restore Expense", kind: :expense, currency: currency)
    first = create_sourced_transaction(user: @user, src_account: bank, dest_account: expense,
                                       amount_minor: 100, currency: currency, description: "Bulk restore 1",
                                       transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_one))
    second = create_sourced_transaction(user: @user, src_account: bank, dest_account: expense,
                                        amount_minor: 200, currency: currency, description: "Bulk restore 2",
                                        transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_two))
    Transaction::Exclude.new(first, user: @user).call
    Transaction::Exclude.new(second, user: @user).call

    post bulk_unexclude_transactions_url, params: {
      transaction_ids: [ first.id, second.id ]
    }, as: :turbo_stream

    assert_response :success
    assert_not first.reload.excluded?
    assert_not second.reload.excluded?
    assert_includes response.body, "action=\"replace\""
  end

  test "bulk_unexclude reports an error for a transaction that is not excluded" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Bulk Restore Mixed Expense", kind: :expense, currency: currency)
    excluded = create_sourced_transaction(user: @user, src_account: bank, dest_account: expense,
                                          amount_minor: 100, currency: currency, description: "Excluded",
                                          transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_one))
    Transaction::Exclude.new(excluded, user: @user).call
    # A transaction that was never excluded is rejected by Transaction::Unexclude.
    not_excluded = create_sourced_transaction(user: @user, src_account: bank, dest_account: expense,
                                              amount_minor: 200, currency: currency, description: "Not excluded",
                                              transacted_at: 2.days.ago, sourceable: simplefin_transactions(:transaction_two))

    post bulk_unexclude_transactions_url, params: {
      transaction_ids: [ excluded.id, not_excluded.id ]
    }, as: :turbo_stream

    assert_response :success
    assert_not excluded.reload.excluded?
    assert_includes response.body, "exclude_error"
  end

  test "bulk_destroy broadcasts sidebar replaces for affected accounts" do
    currency = currencies(:usd)
    transaction = @user.transactions.create!(src_account: accounts(:asset_account), dest_account: accounts(:expense_account),
                                             amount_minor: 300, currency: currency, description: "Bulk destroy bcast",
                                             transacted_at: 1.day.ago)
    transaction.reload

    assert_turbo_stream_broadcasts([ @user, :sidebar ], count: 1) do
      delete bulk_destroy_transactions_url, params: { transaction_ids: [ transaction.id ] }, as: :turbo_stream
    end
  end

  test "bulk_exclude broadcasts sidebar replaces for affected accounts" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Bulk Exclude Bcast Expense", kind: :expense, currency: currency)
    transaction = create_sourced_transaction(user: @user, src_account: bank, dest_account: expense,
                                             amount_minor: 100, currency: currency, description: "Bulk exclude bcast",
                                             transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_one))

    assert_turbo_stream_broadcasts([ @user, :sidebar ], count: 1) do
      post bulk_exclude_transactions_url, params: { transaction_ids: [ transaction.id ] }, as: :turbo_stream
    end
  end

  test "bulk_unexclude broadcasts sidebar replaces for affected accounts" do
    currency = currencies(:usd)
    bank = accounts(:linked_asset)
    expense = Account.create!(user: @user, name: "Bulk Restore Bcast Expense", kind: :expense, currency: currency)
    transaction = create_sourced_transaction(user: @user, src_account: bank, dest_account: expense,
                                             amount_minor: 100, currency: currency, description: "Bulk restore bcast",
                                             transacted_at: 1.day.ago, sourceable: simplefin_transactions(:transaction_one))
    Transaction::Exclude.new(transaction, user: @user).call

    assert_turbo_stream_broadcasts([ @user, :sidebar ], count: 1) do
      post bulk_unexclude_transactions_url, params: { transaction_ids: [ transaction.id ] }, as: :turbo_stream
    end
  end

  private

    # A merged transfer whose two legs touch different banks, plus a row that is
    # newer than both legs but touches neither bank. The unfiltered index anchors
    # the restored rows to that row; an index filtered to :asset_account must
    # anchor to transactions(:one) and restore only the withdrawal leg.
    def merged_pair_for_unmerge
      currency = currencies(:usd)
      withdrawal = Transaction.create!(user: @user, src_account: accounts(:asset_account),
                                       dest_account: accounts(:expense_account), amount_minor: 500,
                                       currency: currency, description: "Unmerge withdrawal leg",
                                       transacted_at: 3.days.ago)
      deposit = Transaction.create!(user: @user, src_account: accounts(:revenue_account),
                                    dest_account: accounts(:linked_asset), amount_minor: 500,
                                    currency: currency, description: "Unmerge deposit leg",
                                    transacted_at: 3.days.ago)
      unrelated = Transaction.create!(user: @user, src_account: accounts(:liability_account),
                                      dest_account: accounts(:expense_account), amount_minor: 100,
                                      currency: currency, description: "Unrelated row",
                                      transacted_at: 60.hours.ago)

      merger = Transaction::Merge.new(withdrawal, deposit, user: @user)
      merger.call

      [ withdrawal, deposit, merger.merged_transaction, unrelated ]
    end
end
