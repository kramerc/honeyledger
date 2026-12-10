require "test_helper"

class AccountSourceTest < ActiveSupport::TestCase
  test "fixture rows match the expected aggregator account" do
    legacy = accounts(:linked_asset)
    join = legacy.account_sources.first

    assert_not_nil join
    assert_equal simplefin_accounts(:linked_one), join.sourceable
  end

  test "DB unique index on (sourceable_type, sourceable_id) blocks a second row" do
    simplefin_account = simplefin_accounts(:linked_one)

    assert_raises(ActiveRecord::RecordNotUnique) do
      AccountSource.create!(
        account: accounts(:asset_account),
        sourceable: simplefin_account
      )
    end
  end

  test "can be queried via the through-association on aggregator account" do
    simplefin_account = simplefin_accounts(:linked_one)

    assert_includes simplefin_account.ledger_accounts, accounts(:linked_asset)
  end

  test "linking a source broadcasts the account's summary header" do
    account = accounts(:asset_account)

    assert_turbo_stream_broadcasts([ account, :summary ], count: 1) do
      AccountSource.create!(account: account, sourceable: simplefin_accounts(:unlinked_one))
    end
  end

  test "unlinking a source broadcasts the account's summary header" do
    account = accounts(:linked_asset)

    assert_turbo_stream_broadcasts([ account, :summary ], count: 1) do
      account.account_sources.sole.destroy!
    end
  end

  test "destroying the account with its sources broadcasts no summary header" do
    account = Account.create!(user: users(:one), currency: currencies(:usd), name: "Closing Account", kind: :asset)
    AccountSource.create!(account: account, sourceable: simplefin_accounts(:unlinked_one))

    # Captured rather than assert_no_turbo_stream_broadcasts, which also counts
    # the broadcast from linking the source above.
    streams = capture_turbo_stream_broadcasts([ account, :summary ]) do
      account.destroy!
    end

    assert account.destroyed?
    assert_empty streams
  end
end
