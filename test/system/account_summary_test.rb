require "application_system_test_case"

class AccountSummaryTest < ApplicationSystemTestCase
  setup do
    @user = users(:one)
    sign_in_as(@user)
  end

  test "an account's transactions page heads the list with its name, kind, and balance" do
    account = accounts(:liability_account)
    account.update!(balance_minor: -12_345)

    visit account_transactions_path(account)

    within("#" + dom_id(account, :summary)) do
      assert_selector "h1", text: account.name
      assert_text "Liability"
      assert_selector ".account-summary__amount--negative", text: "-$123.45"
      assert_text "USD"
      assert_link "Edit account", href: edit_account_path(account)
      assert_link "Account details", href: account_path(account)
      assert_no_selector ".account-summary__sources"
    end
    assert_title(/#{account.name}/)
  end

  test "a linked source shows its reported balance, with a marker only when it differs" do
    account = accounts(:linked_asset)
    account.update!(balance_minor: 100_000)

    visit account_transactions_path(account)

    within("#" + dom_id(account, :summary)) do
      assert_selector ".source-badge", text: "SimpleFIN"
      assert_text "Test Checking"
      assert_text "reports $1,000.00"
      assert_no_text "differs by"
    end

    simplefin_accounts(:linked_one).update!(balance: "1025.50")
    visit account_transactions_path(account)

    within("#" + dom_id(account, :summary)) do
      assert_text "reports $1,025.50"
      assert_selector ".marker", text: "(differs by $25.50)"
    end
  end

  test "a source reporting in another currency shows its own currency and no difference" do
    account = accounts(:linked_asset)
    account.update!(balance_minor: 100_000)
    simplefin_accounts(:linked_one).update!(currency: "EUR", balance: "900.00")

    visit account_transactions_path(account)

    within("#" + dom_id(account, :summary)) do
      assert_text "reports €900.00 EUR"
      assert_no_text "differs by"
    end
  end

  test "the unfiltered transactions page has no account summary" do
    visit transactions_path

    assert_selector "#transactions"
    assert_no_selector ".account-summary"
  end

  test "the summary balance updates live when a transaction is created on the page" do
    account = accounts(:asset_account)
    account.update!(balance_minor: 0)

    visit account_transactions_path(account)
    within("#" + dom_id(account, :summary)) { assert_text "$0.00" }

    fill_in "transaction[description]", with: "Summary live probe"
    select account.name, from: "transaction[src_account_id]"
    select accounts(:expense_account).name, from: "transaction[dest_account_id]"
    fill_in "transaction[amount]", with: "12.34"
    click_button "Create"

    within("#" + dom_id(account, :summary)) do
      assert_selector ".account-summary__amount--negative", text: "-$12.34"
    end
  end

  private

    def dom_id(...)
      ActionView::RecordIdentifier.dom_id(...)
    end
end
