require "test_helper"

class TransactionTest < ActiveSupport::TestCase
  test "creating child transaction marks parent as split" do
    parent = transactions(:one)
    assert_not parent.split, "Parent should not be split initially"

    _child = Transaction.create!(
      user: users(:one),
      parent_transaction: parent,
      category: categories(:one),
      src_account: accounts(:asset_account),
      dest_account: accounts(:liability_account),
      description: "Child transaction",
      amount_minor: 2500,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    parent.reload
    assert parent.split, "Parent should be marked as split after creating child"
  end

  test "destroying last child transaction unmarks parent as split" do
    parent = transactions(:one)

    # Create a child transaction
    child = Transaction.create!(
      user: users(:one),
      parent_transaction: parent,
      category: categories(:one),
      src_account: accounts(:asset_account),
      dest_account: accounts(:liability_account),
      description: "Child transaction",
      amount_minor: 2500,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    parent.reload
    assert parent.split, "Parent should be marked as split"

    # Destroy the child
    child.destroy

    parent.reload
    assert_not parent.split, "Parent should not be marked as split after last child is destroyed"
  end

  test "destroying one of multiple children keeps parent marked as split" do
    parent = transactions(:one)

    # Create two child transactions
    child1 = Transaction.create!(
      user: users(:one),
      parent_transaction: parent,
      category: categories(:one),
      src_account: accounts(:asset_account),
      dest_account: accounts(:liability_account),
      description: "Child transaction 1",
      amount_minor: 2500,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    _child2 = Transaction.create!(
      user: users(:one),
      parent_transaction: parent,
      category: categories(:one),
      src_account: accounts(:asset_account),
      dest_account: accounts(:liability_account),
      description: "Child transaction 2",
      amount_minor: 2500,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    parent.reload
    assert parent.split, "Parent should be marked as split"

    # Destroy one child
    child1.destroy

    parent.reload
    assert parent.split, "Parent should still be marked as split when children remain"
  end

  test "destroying parent destroys child transactions" do
    parent = transactions(:one)

    child = Transaction.create!(
      user: users(:one),
      parent_transaction: parent,
      category: categories(:one),
      src_account: accounts(:asset_account),
      dest_account: accounts(:liability_account),
      description: "Child transaction",
      amount_minor: 2500,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    child_id = child.id

    parent.destroy

    assert_nil Transaction.find_by(id: child_id), "Child transaction should be destroyed with parent"
  end

  test "currency is automatically set from dest account" do
    transaction = Transaction.new(
      user: users(:one),
      src_account: accounts(:one),
      dest_account: accounts(:expense_account),
      amount_minor: 1000,
      description: "Test",
      transacted_at: Time.current
    )

    assert transaction.valid?
    assert_equal accounts(:expense_account).currency_id, transaction.currency_id
  end

  test "currency auto-corrected from dest account when initially mismatched" do
    # Create a dest account with EUR currency to force a mismatch
    eur_account = Account.create!(
      user: users(:one),
      currency: currencies(:eur),
      name: "EUR Expense",
      kind: :expense
    )

    transaction = Transaction.new(
      user: users(:one),
      src_account: accounts(:one),
      dest_account: eur_account,
      amount_minor: 1000,
      description: "Test",
      currency: currencies(:usd), # mismatch
      transacted_at: Time.current
    )

    # before_validation will correct it, so the validation should pass
    assert transaction.valid?
    assert_equal currencies(:eur).id, transaction.currency_id, "Currency should be auto-corrected to dest account currency"
  end

  test "cleared returns true when cleared_at is present" do
    transaction = transactions(:one)
    assert transaction.cleared_at.present?
    assert_equal true, transaction.cleared
  end

  test "cleared returns false when cleared_at is nil" do
    transaction = transactions(:one)
    transaction.cleared_at = nil
    assert_equal false, transaction.cleared
  end

  test "cleared setter casts string '1' to true" do
    transaction = transactions(:one)
    transaction.cleared = "1"
    assert_equal true, transaction.cleared
  end

  test "cleared setter casts string '0' to false" do
    transaction = transactions(:one)
    transaction.cleared = "0"
    assert_equal false, transaction.cleared
  end

  test "setting cleared to true sets cleared_at when nil" do
    transaction = transactions(:one)
    transaction.cleared_at = nil
    transaction.cleared = "1"

    freeze_time do
      transaction.valid?
      assert_equal Time.current, transaction.cleared_at
    end
  end

  test "setting cleared to true preserves existing cleared_at timestamp" do
    transaction = transactions(:one)
    original_cleared_at = transaction.cleared_at
    transaction.cleared = "1"
    transaction.valid?

    assert_equal original_cleared_at, transaction.cleared_at
  end

  test "setting cleared to false clears cleared_at" do
    transaction = transactions(:one)
    assert transaction.cleared_at.present?
    transaction.cleared = "0"
    transaction.valid?

    assert_nil transaction.cleared_at
  end

  test "not setting cleared leaves cleared_at unchanged" do
    transaction = transactions(:one)
    original_cleared_at = transaction.cleared_at
    transaction.description = "Updated"
    transaction.valid?

    assert_equal original_cleared_at, transaction.cleared_at
  end

  test "saving a transaction with a new amount decrements src account balance_minor by the difference" do
    transaction = transactions(:one)
    src = transaction.src_account
    src.reset_balance
    original_balance = src.balance_minor

    transaction.update!(amount_minor: transaction.amount_minor + 1000)

    assert_equal original_balance - 1000, src.reload.balance_minor
  end

  test "saving a transaction with a new amount increments dest account balance_minor by the difference" do
    transaction = transactions(:one)
    dest = transaction.dest_account
    dest.reset_balance
    original_balance = dest.balance_minor

    transaction.update!(amount_minor: transaction.amount_minor + 1000)

    assert_equal original_balance + 1000, dest.reload.balance_minor
  end

  test "saving a transaction without changing amount does not update account balances" do
    transaction = transactions(:one)
    src = transaction.src_account
    dest = transaction.dest_account
    src.reset_balance
    dest.reset_balance
    src_balance = src.balance_minor
    dest_balance = dest.balance_minor

    transaction.update!(description: "Updated description")

    assert_equal src_balance, src.reload.balance_minor
    assert_equal dest_balance, dest.reload.balance_minor
  end

  test "destroying a transaction increments src account balance_minor" do
    transaction = transactions(:one)
    src = transaction.src_account
    src.reset_balance
    original_balance = src.balance_minor

    transaction.destroy!

    assert_equal original_balance + transaction.amount_minor, src.reload.balance_minor
  end

  test "destroying a transaction decrements dest account balance_minor" do
    transaction = transactions(:one)
    dest = transaction.dest_account
    dest.reset_balance
    original_balance = dest.balance_minor

    transaction.destroy!

    assert_equal original_balance - transaction.amount_minor, dest.reload.balance_minor
  end

  test "destroying a transaction with reassigned accounts in-memory reverses balances on original accounts" do
    transaction = transactions(:one)
    original_src = transaction.src_account
    original_dest = transaction.dest_account
    original_src.reset_balance
    original_dest.reset_balance
    original_src_balance = original_src.balance_minor
    original_dest_balance = original_dest.balance_minor

    # Reassign accounts in-memory without saving — destroy! should still reverse the originally persisted accounts
    transaction.src_account = accounts(:liability_account)
    transaction.dest_account = accounts(:asset_account)
    transaction.destroy!

    assert_equal original_src_balance + transaction.amount_minor, original_src.reload.balance_minor
    assert_equal original_dest_balance - transaction.amount_minor, original_dest.reload.balance_minor
  end

  test "creating a transaction decrements src account balance_minor" do
    src = accounts(:asset_account)
    src.reset_balance
    original_balance = src.balance_minor

    Transaction.create!(
      user: users(:one),
      category: categories(:one),
      src_account: src,
      dest_account: accounts(:expense_account),
      description: "New purchase",
      amount_minor: 3000,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    assert_equal original_balance - 3000, src.reload.balance_minor
  end

  test "creating a transaction increments dest account balance_minor" do
    dest = accounts(:asset_account)
    dest.reset_balance
    original_balance = dest.balance_minor

    Transaction.create!(
      user: users(:one),
      category: categories(:one),
      src_account: accounts(:revenue_account),
      dest_account: dest,
      description: "Income",
      amount_minor: 7500,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    assert_equal original_balance + 7500, dest.reload.balance_minor
  end

  test "moving a transaction to different accounts updates all affected balances" do
    transaction = transactions(:one)
    old_src = transaction.src_account
    old_dest = transaction.dest_account
    new_src = accounts(:revenue_account)
    new_dest = accounts(:liability_account)

    old_src.reset_balance
    old_dest.reset_balance
    new_src.reset_balance
    new_dest.reset_balance

    old_src_balance = old_src.balance_minor
    old_dest_balance = old_dest.balance_minor
    new_src_balance = new_src.balance_minor
    new_dest_balance = new_dest.balance_minor
    amount = transaction.amount_minor

    transaction.update!(src_account: new_src, dest_account: new_dest)

    assert_equal old_src_balance + amount, old_src.reload.balance_minor
    assert_equal old_dest_balance - amount, old_dest.reload.balance_minor
    assert_equal new_src_balance - amount, new_src.reload.balance_minor
    assert_equal new_dest_balance + amount, new_dest.reload.balance_minor
  end


  test "creating an FX transaction decrements src account by fx_amount_minor" do
    eur_src = accounts(:eur_asset_account)
    eur_src.reset_balance
    dest = accounts(:expense_account)
    dest.reset_balance
    src_balance = eur_src.balance_minor
    dest_balance = dest.balance_minor

    Transaction.create!(
      user: users(:one),
      category: categories(:one),
      src_account: eur_src,
      dest_account: dest,
      amount_minor: 5000,
      fx_amount_minor: 4600,
      fx_currency: currencies(:eur),
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    assert_equal src_balance - 4600, eur_src.reload.balance_minor
    assert_equal dest_balance + 5000, dest.reload.balance_minor
  end

  test "creating an FX transaction increments dest account by amount_minor not fx_amount_minor" do
    eur_src = accounts(:eur_asset_account)
    dest = accounts(:asset_account)
    dest.reset_balance
    dest_balance = dest.balance_minor

    Transaction.create!(
      user: users(:one),
      category: categories(:one),
      src_account: eur_src,
      dest_account: dest,
      amount_minor: 5000,
      fx_amount_minor: 4600,
      fx_currency: currencies(:eur),
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    assert_equal dest_balance + 5000, dest.reload.balance_minor
  end

  test "destroying an FX transaction reverses src by fx_amount_minor and dest by amount_minor" do
    eur_src = accounts(:eur_asset_account)
    dest = accounts(:expense_account)

    transaction = Transaction.create!(
      user: users(:one),
      category: categories(:one),
      src_account: eur_src,
      dest_account: dest,
      amount_minor: 5000,
      fx_amount_minor: 4600,
      fx_currency: currencies(:eur),
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    eur_src.reset_balance
    dest.reset_balance
    src_balance = eur_src.balance_minor
    dest_balance = dest.balance_minor

    transaction.destroy!

    assert_equal src_balance + 4600, eur_src.reload.balance_minor
    assert_equal dest_balance - 5000, dest.reload.balance_minor
  end

  test "updating fx_amount_minor adjusts src account by the difference" do
    eur_src = accounts(:eur_asset_account)
    dest = accounts(:expense_account)

    transaction = Transaction.create!(
      user: users(:one),
      category: categories(:one),
      src_account: eur_src,
      dest_account: dest,
      amount_minor: 5000,
      fx_amount_minor: 4600,
      fx_currency: currencies(:eur),
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    eur_src.reset_balance
    src_balance = eur_src.balance_minor

    transaction.update!(fx_amount_minor: 4800)

    assert_equal src_balance - 200, eur_src.reload.balance_minor
  end

  test "validates src_account is accessible to user" do
    transaction = Transaction.new(
      user: users(:one),
      src_account: accounts(:two), # belongs to users(:two)
      dest_account: accounts(:asset_account),
      amount_minor: 1000,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    assert_not transaction.valid?
    assert_includes transaction.errors[:src_account], "must be accessible to you"
  end

  test "validates dest_account is accessible to user" do
    transaction = Transaction.new(
      user: users(:one),
      src_account: accounts(:asset_account),
      dest_account: accounts(:two), # belongs to users(:two)
      amount_minor: 1000,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    assert_not transaction.valid?
    assert_includes transaction.errors[:dest_account], "must be accessible to you"
  end

  test "validates accounts cannot be the same" do
    transaction = Transaction.new(
      user: users(:one),
      src_account: accounts(:one),
      dest_account: accounts(:one),
      amount_minor: 1000,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    assert_not transaction.valid?
    assert_includes transaction.errors[:src_account], "cannot be the same as dest account"
  end

  test "validates revenue to expense is invalid" do
    transaction = Transaction.new(
      user: users(:one),
      src_account: accounts(:revenue_account),
      dest_account: accounts(:expense_account),
      amount_minor: 1000,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    assert_not transaction.valid?
    assert_includes transaction.errors[:dest_account], "must be an asset, liability, or equity account"
    assert_includes transaction.errors[:src_account], "must be an asset, liability, or equity account"
  end

  test "validates expense to revenue is invalid" do
    transaction = Transaction.new(
      user: users(:one),
      src_account: accounts(:expense_account),
      dest_account: accounts(:revenue_account),
      amount_minor: 1000,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    assert_not transaction.valid?
    assert_includes transaction.errors[:dest_account], "must be an asset, liability, or equity account"
  end

  test "validates expense to expense is invalid" do
    second_expense = Account.create!(user: users(:one), currency: currencies(:usd), name: "Other Expense", kind: :expense)
    transaction = Transaction.new(
      user: users(:one),
      src_account: accounts(:expense_account),
      dest_account: second_expense,
      amount_minor: 1000,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    assert_not transaction.valid?
    assert_includes transaction.errors[:dest_account], "must be an asset, liability, or equity account"
  end

  test "validates revenue to revenue is invalid" do
    second_revenue = Account.create!(user: users(:one), currency: currencies(:usd), name: "Other Revenue", kind: :revenue)
    transaction = Transaction.new(
      user: users(:one),
      src_account: accounts(:revenue_account),
      dest_account: second_revenue,
      amount_minor: 1000,
      currency: currencies(:usd),
      transacted_at: Time.current
    )

    assert_not transaction.valid?
    assert_includes transaction.errors[:dest_account], "must be an asset, liability, or equity account"
  end

  test "has_fx? returns true when fx_amount_minor and fx_currency are present" do
    transaction = transactions(:one)
    transaction.fx_amount_minor = 1200
    transaction.fx_currency = currencies(:eur)

    assert transaction.has_fx?
  end

  test "has_fx? returns false when fx fields are absent" do
    transaction = transactions(:one)

    assert_not transaction.has_fx?
  end

  test "src_account is required for opening balance transactions" do
    transaction = Transaction.new(
      user: users(:two),
      dest_account: accounts(:asset_account_with_opening_balance),
      amount_minor: 1000,
      currency: currencies(:usd),
      transacted_at: 1.month.ago,
      opening_balance: true
    )

    assert_not transaction.valid?
    assert_includes transaction.errors[:src_account], "must exist"
  end

  test "dest_account is required for opening balance transactions" do
    transaction = Transaction.new(
      user: users(:two),
      src_account: accounts(:opening_balance_revenue),
      amount_minor: 1000,
      currency: currencies(:usd),
      transacted_at: 1.month.ago,
      opening_balance: true
    )

    assert_not transaction.valid?
    assert_includes transaction.errors[:dest_account], "must exist"
  end

  test "opening_balance_target_account returns nil for a regular transaction" do
    assert_nil transactions(:one).opening_balance_target_account
  end

  test "opening_balance_target_account returns the real dest account for a positive opening balance" do
    # src is the virtual opening balance revenue account; dest is the real asset account
    t = transactions(:opening_balance_revenue)
    assert_equal accounts(:asset_account_with_opening_balance), t.opening_balance_target_account
  end

  test "opening_balance_target_account returns the real src account for a negative opening balance" do
    # src is the real liability account; dest is the virtual opening balance expense account
    t = transactions(:opening_balance_expense)
    assert_equal accounts(:liability_account_with_opening_balance), t.opening_balance_target_account
  end

  test "creating a transaction broadcasts a sidebar update for the asset side only" do
    streams = capture_turbo_stream_broadcasts([ users(:one), :sidebar ]) do
      Transaction.create!(
        user: users(:one),
        src_account: accounts(:asset_account),
        dest_account: accounts(:expense_account),
        description: "Lunch",
        amount_minor: 1234,
        currency: currencies(:usd),
        transacted_at: Time.current
      )
    end

    targets = streams.map { |s| s["target"] }.sort
    # The expense account is real but not listed in the sidebar, so it gets no stream.
    assert_equal [ ActionView::RecordIdentifier.dom_id(accounts(:asset_account), :sidebar_link) ], targets
    assert streams.all? { |s| s["action"] == "update" }
  end

  test "creating a transaction broadcasts the summary header of both real accounts" do
    asset = accounts(:asset_account)
    expense = accounts(:expense_account)

    assert_turbo_stream_broadcasts([ asset, :summary ], count: 1) do
      assert_turbo_stream_broadcasts([ expense, :summary ], count: 1) do
        Transaction.create!(
          user: users(:one), src_account: asset, dest_account: expense, description: "Lunch",
          amount_minor: 1234, currency: currencies(:usd), transacted_at: Time.current
        )
      end
    end
  end

  test "collecting_sidebar_broadcasts broadcasts each account's summary header once" do
    asset = accounts(:asset_account)

    assert_turbo_stream_broadcasts([ asset, :summary ], count: 1) do
      Transaction.collecting_sidebar_broadcasts do
        2.times do |index|
          Transaction.create!(
            user: users(:one), src_account: asset, dest_account: accounts(:expense_account),
            description: "Lunch #{index}", amount_minor: 100, currency: currencies(:usd), transacted_at: Time.current
          )
        end
      end
    end
  end

  test "creating an opening balance transaction broadcasts only the real account" do
    real = accounts(:asset_account)
    virtual = Account.opening_balance_for(user: users(:one), kind: :revenue)

    streams = capture_turbo_stream_broadcasts([ users(:one), :sidebar ]) do
      Transaction.create!(
        user: users(:one),
        src_account: virtual,
        dest_account: real,
        amount_minor: 5000,
        currency: currencies(:usd),
        transacted_at: 1.month.ago,
        opening_balance: true
      )
    end

    assert_equal 1, streams.size
    assert_equal ActionView::RecordIdentifier.dom_id(real, :sidebar_link), streams.first["target"]
  end

  test "updating description-only still broadcasts sidebar" do
    transaction = transactions(:one)

    streams = capture_turbo_stream_broadcasts([ users(:one), :sidebar ]) do
      transaction.update!(description: "Renamed")
    end

    targets = streams.map { |s| s["target"] }
    assert_equal [ ActionView::RecordIdentifier.dom_id(transaction.src_account, :sidebar_link) ], targets
  end

  test "updating with src account reassignment broadcasts old src, new src, and dest" do
    transaction = transactions(:one)
    new_src = accounts(:liability_account)
    old_src = transaction.src_account
    dest = transaction.dest_account

    streams = capture_turbo_stream_broadcasts([ users(:one), :sidebar ]) do
      transaction.update!(src_account: new_src)
    end

    targets = streams.map { |s| s["target"] }.sort
    expected = [
      ActionView::RecordIdentifier.dom_id(old_src, :sidebar_link),
      ActionView::RecordIdentifier.dom_id(new_src, :sidebar_link)
    ].sort
    assert_equal expected, targets
    refute_includes targets, ActionView::RecordIdentifier.dom_id(dest, :sidebar_link)
  end

  test "updating with dest account reassignment between expense accounts broadcasts only src" do
    transaction = transactions(:one)
    new_dest = Account.create!(user: users(:one), currency: currencies(:usd), name: "Dining", kind: :expense)
    old_dest = transaction.dest_account
    src = transaction.src_account

    streams = capture_turbo_stream_broadcasts([ users(:one), :sidebar ]) do
      transaction.update!(dest_account: new_dest)
    end

    targets = streams.map { |s| s["target"] }
    assert_equal [ ActionView::RecordIdentifier.dom_id(src, :sidebar_link) ], targets
    refute_includes targets, ActionView::RecordIdentifier.dom_id(old_dest, :sidebar_link)
    refute_includes targets, ActionView::RecordIdentifier.dom_id(new_dest, :sidebar_link)
  end

  test "destroying a transaction broadcasts the persisted src" do
    transaction = transactions(:one)
    src = transaction.src_account

    streams = capture_turbo_stream_broadcasts([ users(:one), :sidebar ]) do
      transaction.destroy!
    end

    targets = streams.map { |s| s["target"] }
    assert_equal [ ActionView::RecordIdentifier.dom_id(src, :sidebar_link) ], targets
  end

  test "destroying with in-memory account reassignment still broadcasts persisted accounts" do
    transaction = transactions(:one)
    persisted_src = transaction.src_account
    other_account = accounts(:liability_account)

    streams = capture_turbo_stream_broadcasts([ users(:one), :sidebar ]) do
      transaction.src_account = other_account
      transaction.destroy!
    end

    targets = streams.map { |s| s["target"] }
    assert_equal [ ActionView::RecordIdentifier.dom_id(persisted_src, :sidebar_link) ], targets
    refute_includes targets, ActionView::RecordIdentifier.dom_id(other_account, :sidebar_link)
  end

  test "excludable? is true for a sourced, plain transaction" do
    transaction = create_sourced_transaction(
      user: users(:one),
      src_account: accounts(:linked_asset),
      dest_account: accounts(:expense_account),
      amount_minor: 500,
      currency: currencies(:usd),
      description: "Sourced",
      transacted_at: 1.day.ago,
      sourceable: simplefin_transactions(:transaction_one)
    )

    assert transaction.excludable?
  end

  test "excludable? is false without a source" do
    transaction = Transaction.create!(
      user: users(:one),
      src_account: accounts(:asset_account),
      dest_account: accounts(:expense_account),
      amount_minor: 500,
      currency: currencies(:usd),
      description: "Manual",
      transacted_at: 1.day.ago
    )

    assert_not transaction.excludable?
  end

  test "excludable? is false when already excluded" do
    transaction = create_sourced_transaction(
      user: users(:one),
      src_account: accounts(:linked_asset),
      dest_account: accounts(:expense_account),
      amount_minor: 500,
      currency: currencies(:usd),
      description: "Already excluded",
      transacted_at: 1.day.ago,
      sourceable: simplefin_transactions(:transaction_one)
    )
    transaction.update_columns(excluded_at: Time.current)

    assert_not transaction.reload.excludable?
  end

  test "excludable? is false for opening balance, merged, split, and child transactions" do
    # Each sourced transaction needs a distinct sourceable.
    sourced = lambda do |sourceable|
      create_sourced_transaction(
        user: users(:one),
        src_account: accounts(:linked_asset),
        dest_account: accounts(:expense_account),
        amount_minor: 500,
        currency: currencies(:usd),
        description: "Guarded",
        transacted_at: 1.day.ago,
        sourceable: sourceable
      )
    end

    opening = sourced.call(simplefin_transactions(:transaction_one))
    opening.update_columns(opening_balance: true)
    assert_not opening.reload.excludable?, "opening balance must not be excludable"

    merged = sourced.call(simplefin_transactions(:transaction_two))
    merged.update_columns(merged_into_id: transactions(:two).id)
    assert_not merged.reload.excludable?, "merged transactions must not be excludable"

    split = sourced.call(simplefin_transactions(:reconciled_one))
    split.update_columns(split: true)
    assert_not split.reload.excludable?, "split parents must not be excludable"

    child = sourced.call(simplefin_transactions(:reconciled_two))
    child.update_columns(parent_transaction_id: transactions(:one).id)
    assert_not child.reload.excludable?, "child transactions must not be excludable"
  end

  # badge_transaction_sources / own_badge_sources

  test "own_badge_sources returns the transaction's own sources" do
    transaction = create_sourced_transaction(
      user: users(:one),
      src_account: accounts(:linked_asset),
      dest_account: accounts(:expense_account),
      amount_minor: 500,
      currency: currencies(:usd),
      description: "Own",
      transacted_at: 1.day.ago,
      sourceable: simplefin_transactions(:transaction_one)
    )

    assert_equal [ simplefin_transactions(:transaction_one) ],
                 transaction.own_badge_sources.map(&:sourceable)
  end

  test "badge_transaction_sources returns only own sources for a non-merged transaction" do
    transaction = create_sourced_transaction(
      user: users(:one),
      src_account: accounts(:linked_asset),
      dest_account: accounts(:expense_account),
      amount_minor: 500,
      currency: currencies(:usd),
      description: "Own",
      transacted_at: 1.day.ago,
      sourceable: simplefin_transactions(:transaction_one)
    )

    assert_equal [ simplefin_transactions(:transaction_one) ],
                 transaction.badge_transaction_sources.map(&:sourceable)
  end

  test "badge_transaction_sources on a merge result aggregates each merged origin's sources" do
    result, = merged_transfer(
      leg_a_source: simplefin_transactions(:transaction_one),
      leg_b_source: lunchflow_transactions(:transaction_one)
    )

    sourceables = result.badge_transaction_sources.map(&:sourceable)
    assert_equal 2, sourceables.size
    assert_includes sourceables, simplefin_transactions(:transaction_one)
    assert_includes sourceables, lunchflow_transactions(:transaction_one)
  end

  test "badge_transaction_sources combines a merge result's own source with its origins'" do
    result, = merged_transfer(leg_a_source: simplefin_transactions(:transaction_one))
    # A merge result is created sourceless, but a later attach (e.g. a manual link)
    # can still give it its own source — both surfaces must appear.
    TransactionSource.create!(ledger_transaction: result, sourceable: lunchflow_transactions(:transaction_one))

    sourceables = result.reload.badge_transaction_sources.map(&:sourceable)
    assert_includes sourceables, lunchflow_transactions(:transaction_one) # own
    assert_includes sourceables, simplefin_transactions(:transaction_one) # from merged origin
  end

  test "badge_transaction_sources is empty for a sourceless merge result" do
    result, = merged_transfer

    assert_empty result.badge_transaction_sources
  end

  test "badge_transaction_sources reuses fully preloaded merged origins" do
    result, = merged_transfer(
      leg_a_source: simplefin_transactions(:transaction_one),
      leg_b_source: lunchflow_transactions(:transaction_one)
    )
    preloaded = Transaction
      .includes(transaction_sources: :sourceable, merged_sources: { transaction_sources: :sourceable })
      .find(result.id)

    assert_equal 2, preloaded.badge_transaction_sources.map(&:sourceable).size
  end

  test "a 1,000 ETH transaction saves exactly and moves both balances by the full amount" do
    eth = eth_currency
    wallet = Account.create!(user: users(:one), currency: eth, name: "ETH Wallet", kind: :asset)
    exchange = Account.create!(user: users(:one), currency: eth, name: "ETH Exchange", kind: :asset)

    transaction = Transaction.create!(
      user: users(:one), src_account: exchange, dest_account: wallet,
      amount: "1000", currency: eth, description: "Withdrawal", transacted_at: Time.current
    )

    transaction.reload
    assert_equal 10**21, transaction.amount_minor
    assert_kind_of Integer, transaction.amount_minor
    assert_equal BigDecimal("1000"), transaction.amount
    assert_equal 10**21, wallet.reload.balance_minor
    assert_equal(-10**21, exchange.reload.balance_minor)
  end

  test "an 18-decimal amount keeps its smallest unit through save and reload" do
    eth = eth_currency
    wallet = Account.create!(user: users(:one), currency: eth, name: "ETH Wallet", kind: :asset)

    transaction = Transaction.create!(
      user: users(:one), src_account: accounts(:revenue_account), dest_account: wallet,
      amount: "1000.000000000000000001", currency: eth, description: "Deposit", transacted_at: Time.current
    )

    assert_equal 10**21 + 1, transaction.reload.amount_minor
    assert_equal BigDecimal("1000.000000000000000001"), transaction.amount
  end

  test "a BTC transaction above the old integer limit saves" do
    btc = currencies(:btc)
    wallet = Account.create!(user: users(:one), currency: btc, name: "BTC Wallet", kind: :asset)

    transaction = Transaction.create!(
      user: users(:one), src_account: accounts(:revenue_account), dest_account: wallet,
      amount: "21.5", currency: btc, description: "Deposit", transacted_at: Time.current
    )

    assert_equal 2_150_000_000, transaction.reload.amount_minor
    assert_equal 2_150_000_000, wallet.reload.balance_minor
  end

  test "an 18-decimal fx amount debits the source account exactly" do
    eth = eth_currency
    wallet = Account.create!(user: users(:one), currency: eth, name: "ETH Wallet", kind: :asset)

    transaction = Transaction.create!(
      user: users(:one), src_account: wallet, dest_account: accounts(:expense_account),
      amount_minor: 300_000, currency: currencies(:usd),
      fx_amount: "1.5", fx_currency: eth, description: "Card spend", transacted_at: Time.current
    )

    assert_equal 15 * 10**17, transaction.reload.fx_amount_minor
    assert_equal(-15 * 10**17, wallet.reload.balance_minor)
  end

  test "the largest 78-digit minor amount saves" do
    transaction = minor_unit_transaction(amount_minor: "9" * 78)

    assert transaction.save, transaction.errors.full_messages.to_sentence
    assert_equal 10**78 - 1, transaction.reload.amount_minor
  end

  test "a non-integer minor amount fails validation instead of reaching the database" do
    %w[ 12.5 1e3 1_000 abc ].each do |raw|
      transaction = minor_unit_transaction(amount_minor: raw)

      assert_not transaction.valid?, "#{raw} should be invalid"
      assert transaction.errors.include?(:amount_minor), "#{raw} should error on amount_minor"
    end
  end

  test "a minor amount wider than 78 digits fails validation" do
    [ "9" * 79, "9" * 100, 10**78 ].each do |raw|
      transaction = minor_unit_transaction(amount_minor: raw)

      assert_not transaction.valid?
      assert transaction.errors.include?(:amount_minor)
    end
  end

  test "a non-integer fx minor amount fails validation instead of being stored as nil" do
    transaction = minor_unit_transaction(amount_minor: 5000, fx_amount_minor: "1.5", fx_currency: currencies(:eur))

    assert_not transaction.valid?
    assert transaction.errors.include?(:fx_amount_minor)
  end

  test "a minor amount zero-padded past the type's length cap fails validation instead of saving nil" do
    padded = "0" * MinorUnitsType::MAX_STRING_LENGTH + "1"
    transaction = minor_unit_transaction(amount_minor: padded)

    assert_not transaction.valid?
    assert transaction.errors.include?(:amount_minor)
  end

  test "an fx minor amount zero-padded past the type's length cap fails validation instead of clearing it" do
    padded = "0" * MinorUnitsType::MAX_STRING_LENGTH + "1"
    transaction = minor_unit_transaction(amount_minor: 5000, fx_amount_minor: padded, fx_currency: currencies(:eur))

    assert_not transaction.valid?
    assert transaction.errors.include?(:fx_amount_minor)
  end

  test "a decimal amount too large for the minor-unit column fails validation" do
    transaction = minor_unit_transaction(amount: "1e80")

    assert_not transaction.valid?
    assert_includes transaction.errors[:amount], "is too large"
  end

  test "a decimal fx amount too large for the minor-unit column fails validation" do
    transaction = minor_unit_transaction(amount_minor: 5000, fx_amount: "1e80", fx_currency: currencies(:eur))

    assert_not transaction.valid?
    assert_includes transaction.errors[:fx_amount], "is too large"
  end

  test "a minor amount assigned as a long string is stored without truncation" do
    transaction = Transaction.new(amount_minor: "1000000000000000000001")

    assert_equal 1_000_000_000_000_000_000_001, transaction.amount_minor
  end

  # counterpart_kind

  test "counterpart_kind posts to the party's existing account of that kind" do
    expense = accounts(:expense_account)
    revenue = Account.create!(user: users(:one), currency: currencies(:usd), name: expense.name.upcase, kind: :revenue)
    transaction = build_counterpart_transaction(src: expense, dest: accounts(:asset_account), kind: "revenue")

    assert_no_difference("Account.count") { transaction.save! }

    assert_equal revenue, transaction.src_account
    assert_equal(-1000, revenue.reload.balance_minor)
    assert_equal 0, expense.reload.balance_minor.to_i
  end

  test "counterpart_kind creates the party's missing account with the transaction" do
    transaction = build_counterpart_transaction(src: accounts(:asset_account), dest: accounts(:revenue_account), kind: "expense")

    assert_difference("Account.count", 1) { transaction.save! }

    created = transaction.reload.dest_account
    assert created.expense?
    assert_equal [ "Revenue Account", currencies(:usd), 1000 ], [ created.name, created.currency, created.balance_minor ]
  end

  test "counterpart_kind moves a saved transaction and both balances" do
    transaction = build_counterpart_transaction(src: accounts(:revenue_account), dest: accounts(:asset_account))
    transaction.save!
    before = accounts(:revenue_account).reload.balance_minor

    transaction.update!(counterpart_kind: "expense")

    assert transaction.src_account.expense?
    assert_equal(-1000, transaction.src_account.reload.balance_minor)
    assert_equal before + 1000, accounts(:revenue_account).reload.balance_minor
  end

  test "counterpart_kind uses an account created while the transaction was saving" do
    [ false, true ].each do |past_validation|
      party = Account.create!(user: users(:one), currency: currencies(:usd), name: "Raced Party #{past_validation}", kind: :revenue)
      transaction = build_counterpart_transaction(src: party, dest: accounts(:asset_account), kind: "expense")
      assert transaction.valid?
      winner = Account.create!(user: users(:one), currency: currencies(:usd), name: party.name, kind: :expense)

      # Past its own validation, only the unique index catches the duplicate.
      transaction.src_account.define_singleton_method(:valid?) { |*| true } if past_validation
      assert_no_difference("Account.count") { assert transaction.save(validate: false) }

      assert_equal winner, transaction.reload.src_account
      assert_equal(-1000, winner.reload.balance_minor)
    end
  end

  test "counterpart_kind rejects an account created in another currency while the transaction was saving" do
    transaction = build_counterpart_transaction(src: accounts(:revenue_account), dest: accounts(:asset_account), kind: "expense")
    assert transaction.valid?
    Account.create!(user: users(:one), currency: currencies(:eur), name: "Revenue Account", kind: :expense)

    assert_no_difference([ "Account.count", "Transaction.count" ]) { assert_not transaction.save(validate: false) }
    assert_equal [ "Revenue Account already has another expense account, in EUR" ], transaction.errors[:base]
  end

  test "counterpart_kind creates no account when the transaction is rejected" do
    transaction = build_counterpart_transaction(src: accounts(:revenue_account), dest: accounts(:asset_account), kind: "expense")
    transaction.transacted_at = nil

    assert_no_difference("Account.count") { assert_not transaction.save }
  end

  test "counterpart_kind rejects a party whose other account is in another currency" do
    Account.create!(user: users(:one), currency: currencies(:eur), name: "Expense Account", kind: :revenue)
    transaction = build_counterpart_transaction(src: accounts(:expense_account), dest: accounts(:asset_account), kind: "revenue")

    2.times { assert_not transaction.valid? }
    assert_equal [ "Expense Account already has another revenue account, in EUR" ], transaction.errors[:base]
    assert_equal accounts(:expense_account), transaction.src_account
  end

  test "counterpart_kind leaves a transfer and someone else's account alone" do
    transfer = build_counterpart_transaction(src: accounts(:asset_account), dest: accounts(:liability_account), kind: "expense")
    assert transfer.valid?
    assert_equal accounts(:liability_account), transfer.dest_account

    foreign = accounts(:expense_account_with_opening_balance)
    transaction = build_counterpart_transaction(src: foreign, dest: accounts(:asset_account), kind: "revenue")
    assert_not transaction.valid?
    assert_equal foreign, transaction.src_account
  end

  test "counterpart_kind takes only expense or revenue" do
    transaction = build_counterpart_transaction(src: accounts(:expense_account), dest: accounts(:asset_account), kind: "asset")

    assert_not transaction.valid?
    assert transaction.errors.of_kind?(:counterpart_kind, :inclusion)
  end

  private

    def minor_unit_transaction(**attributes)
      Transaction.new(
        user: users(:one), src_account: accounts(:asset_account), dest_account: accounts(:expense_account),
        currency: currencies(:usd), description: "Minor unit check", transacted_at: Time.current, **attributes
      )
    end

    def eth_currency
      currencies(:eth)
    end

    # Builds two non-transfer legs (asset→expense and revenue→asset) that pair into a
    # transfer, attaches the given sources to the legs, and merges them. Returns
    # [merge_result, leg_a, leg_b]; the result itself is created sourceless.
    def merged_transfer(leg_a_source: nil, leg_b_source: nil)
      leg_a = Transaction.create!(
        user: users(:one), src_account: accounts(:asset_account),
        dest_account: accounts(:expense_account), amount_minor: 5000,
        currency: currencies(:usd), description: "Leg A", transacted_at: 2.days.ago
      )
      leg_b = Transaction.create!(
        user: users(:one), src_account: accounts(:revenue_account),
        dest_account: accounts(:linked_asset), amount_minor: 5000,
        currency: currencies(:usd), description: "Leg B", transacted_at: 2.days.ago
      )
      TransactionSource.create!(ledger_transaction: leg_a, sourceable: leg_a_source) if leg_a_source
      TransactionSource.create!(ledger_transaction: leg_b, sourceable: leg_b_source) if leg_b_source

      merger = Transaction::Merge.new(leg_a, leg_b, user: users(:one))
      assert merger.call, merger.errors.to_sentence
      [ merger.merged_transaction, leg_a, leg_b ]
    end

    def build_counterpart_transaction(src:, dest:, kind: nil)
      Transaction.new(user: users(:one), src_account: src, dest_account: dest, amount_minor: 1000,
        description: "Counterpart kind", transacted_at: Time.current, counterpart_kind: kind)
    end
end
