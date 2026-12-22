require "test_helper"
require "rake"
require_relative "../test_helpers/demo_data_test_helper"

class DemoDataTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include DemoDataTestHelper

  test "every balance matches its transactions" do
    user = seed_demo_data

    user.accounts.real.each do |account|
      assert_no_changes(-> { account.reload.balance_minor }, account.name) { account.reset_balance }
    end
    assert_operator user.accounts.find_by!(name: "Rewards Credit Card").balance_minor, :<, 0
    assert_equal "EUR", user.accounts.find_by!(name: "Travel Fund (EUR)").currency.code
    assert_equal 8, user.categories.count
    assert_equal 3, user.import_rules.count
    assert user.authenticate(DemoData::PASSWORD)
  end

  test "the brokerage's ledger balance is the cash its aggregator account reports" do
    brokerage = seed_demo_data.accounts.find_by!(name: "Example Brokerage")
    source = brokerage.sources_with_positions.sole

    assert_equal 4, source.positions.size
    assert_equal brokerage.balance_minor, source.cash_split.cash_minor
    assert_equal source.holdings.sum(:market_value_minor), source.cash_split.investments_minor
  end

  test "seeding enqueues no jobs, so nothing contacts an aggregator" do
    assert_no_enqueued_jobs { seed_demo_data }

    assert_equal "simplefin.invalid", URI(User.find_by!(email: DemoData::EMAIL).simplefin_connection.url).host
  end

  test "seeding broadcasts nothing, on a first run or a re-run" do
    2.times { assert_no_notifications("broadcast.action_cable") { seed_demo_data } }
  end

  test "only the dates depend on the day it runs" do
    snapshots = [ "2026-03-01 00:30", "2026-03-31 23:30", "2028-02-29 12:00" ].map do |time|
      now = Time.zone.parse(time)
      user = seed_demo_data(now: now)
      assert_operator user.transactions.maximum(:transacted_at), :<, now
      assert_operator user.transactions.maximum(:transacted_at), :>, now - 6.days
      snapshot(user)
    end

    assert_equal 1, snapshots.uniq.size
  end

  test "a re-run discards changes to the demo user and leaves other users alone" do
    now = Time.current
    user = seed_demo_data(now: now)
    original = snapshot(user)
    checking = user.accounts.find_by!(name: "Everyday Checking")
    user.sessions.create!
    user.update!(password: "something else")
    user.categories.first.destroy!
    user.lunchflow_connection = Lunchflow::Connection.create!(user: user, api_key: "not-a-real-key")
    simplefin_transaction = user.simplefin_accounts.sole.transactions.create!(remote_id: "extra", amount: "-1.00", description: "Extra row")
    create_sourced_transaction(sourceable: simplefin_transaction, user: user, amount: "1.00", transacted_at: now,
      description: "Extra row", src_account: checking, dest_account: user.accounts.expense.real.first)
    others = -> { [ User, Account, Transaction ].map { |model| other_rows(model, user).order(:id).map(&:attributes) } }
    others_before = others.call

    reseeded = seed_demo_data(now: now)

    assert_equal original, snapshot(reseeded)
    assert reseeded.authenticate(DemoData::PASSWORD)
    assert_not User.exists?(user.id)
    user = reseeded # what `others` leaves out from here on
    assert_equal others_before, others.call
    assert_empty TransactionSource.where(sourceable: simplefin_transaction)
  end

  test "a user who signed up with the demo email is left alone" do
    user = User.create!(email: DemoData::EMAIL, password: "their own password")

    error = assert_raises(DemoData::Error) { seed_demo_data }

    assert_match(/not created by this task/, error.message)
    assert_equal user, User.find_by(email: DemoData::EMAIL)
    assert_empty user.accounts
  end

  test "a failed run keeps the previous demo user" do
    user = seed_demo_data
    Currency.find_by!(code: "EUR").update_columns(code: "XEU")

    error = assert_raises(DemoData::Error) { seed_demo_data }

    assert_match(/db:seed/, error.message)
    assert User.exists?(user.id)
  end

  test "it refuses to run outside development" do
    %w[test production].each do |environment|
      Rails.stub(:env, environment.inquiry) do
        assert_no_difference("User.count") { assert_raises(DemoData::Error) { DemoData.seed } }
      end
    end
  end

  test "the rake task checks the database's environment, then seeds" do
    with_demo_task do |task, calls|
      output, = capture_io { Rails.stub(:env, "development".inquiry) { task.invoke } }

      assert_equal [ :environment_checked ], calls
      assert_includes output, "Demo user ready: demo@example.com / password123"
      assert_match(/Example Brokerage +2693\.58 USD/, output)
    end
  end

  test "the rake task aborts with the reason outside development" do
    with_demo_task do |task, _calls|
      _, error_output = capture_io { assert_raises(SystemExit) { task.invoke } }

      assert_match(/development only, not test/, error_output)
    end
  end

  private

    # Everything a re-run promises to reproduce, dates and ids aside.
    def snapshot(user)
      {
        accounts: user.accounts.order(:kind, :name).pluck(:kind, :name, :balance_minor),
        transactions: user.transactions.order(:id).map do |transaction|
          [ transaction.description, transaction.amount_minor, transaction.fx_amount_minor, transaction.src_account.name,
            transaction.dest_account.name, transaction.category&.name, transaction.cleared_at.present? ]
        end,
        categories: user.categories.order(:name).pluck(:name),
        import_rules: user.import_rules.order(:priority).pluck(:match_pattern),
        holdings: user.simplefin_accounts.sole.positions.map { |holding| [ holding.symbol, holding.shares, holding.market_value_minor ] },
        lunchflow: user.lunchflow_connection.present?
      }
    end

    def other_rows(model, user)
      model == User ? model.where.not(id: user.id) : model.where.not(user_id: user.id)
    end

    # A Rake application of its own, so loading the task here can't add to or
    # run the real ones; the prerequisite would connect to the development database.
    def with_demo_task
      calls = []
      Rake.with_application do
        Rake::Task.define_task("db:check_protected_environments") { calls << :environment_checked }
        load Rails.root.join("lib/tasks/demo.rake").to_s
        yield Rake::Task["demo:seed"], calls
      end
    end
end
