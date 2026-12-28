require "application_system_test_case"

class AccountsTest < ApplicationSystemTestCase
  setup do
    @user = users(:one)
    sign_in_as(@user)
  end

  test "renaming an account updates the sidebar live and preserves the active class" do
    account = accounts(:asset_account)
    link_id = "##{ActionView::RecordIdentifier.dom_id(account, :sidebar_link)}"
    active_link_selector = "a.active[href='#{account_transactions_path(account)}']"

    visit account_path(account)
    assert_selector active_link_selector

    Account.find(account.id).update!(name: "Freshly Renamed")

    within(link_id) do
      assert_text "Freshly Renamed"
    end
    assert_selector active_link_selector
  end

  test "the sidebar lists asset and liability accounts but not expense or revenue accounts" do
    visit transactions_path

    within "#main-sidebar" do
      assert_selector "##{Account.sidebar_kind_target_id("asset")}", text: accounts(:asset_account).name
      assert_selector "##{Account.sidebar_kind_target_id("liability")}", text: accounts(:liability_account).name
      assert_no_selector "##{Account.sidebar_kind_target_id("expense")}"
      assert_no_selector "##{Account.sidebar_kind_target_id("revenue")}"
      assert_no_selector "##{ActionView::RecordIdentifier.dom_id(accounts(:expense_account), :sidebar_item)}"
      assert_no_selector "##{ActionView::RecordIdentifier.dom_id(accounts(:revenue_account), :sidebar_item)}"
    end
  end

  test "account form validation errors are listed in an error panel" do
    visit new_account_path
    click_button "Create Account"

    within ".error-panel" do
      assert_text "Name can't be blank"
    end
  end

  test "creating a new account makes it appear in the sidebar live" do
    visit transactions_path

    new_account = Account.create!(
      user: @user,
      currency: currencies(:usd),
      name: "Live Insert Probe",
      kind: :liability
    )

    within("#sidebar_accounts_liability") do
      assert_selector "##{ActionView::RecordIdentifier.dom_id(new_account, :sidebar_item)}"
      assert_text "Live Insert Probe"
    end
  end

  test "the sidebar pencil navigates to the account edit page" do
    account = accounts(:asset_account)
    link_id = "##{ActionView::RecordIdentifier.dom_id(account, :sidebar_link)}"

    visit transactions_path

    find(link_id).hover
    within(link_id) do
      find(".account__edit-pencil").click
    end

    assert_current_path edit_account_path(account)
  end

  test "account detail page lists every linked aggregator source" do
    account = accounts(:linked_asset)
    AccountSource.create!(account: account, sourceable: lunchflow_accounts(:unlinked_one))

    visit account_path(account)

    within('[data-testid="account-sources"]') do
      assert_text "SimpleFIN"
      assert_text "Lunch Flow"
    end
  end

  test "unlinking from the account detail page returns to the account detail page" do
    account = accounts(:linked_asset)
    visit account_path(account)

    within('[data-testid="account-sources"]') do
      accept_confirm do
        click_button "Unlink"
      end
    end

    assert_current_path account_path(account)
    assert_text "SimpleFIN account unlinked successfully."
  end

  test "destroying an account removes it from the sidebar live" do
    account = Account.create!(
      user: @user,
      currency: currencies(:usd),
      name: "Live Delete Probe",
      kind: :asset
    )
    visit transactions_path
    assert_selector "##{ActionView::RecordIdentifier.dom_id(account, :sidebar_item)}"

    account.destroy!

    assert_no_selector "##{ActionView::RecordIdentifier.dom_id(account, :sidebar_item)}"
  end

  test "the accounts index groups accounts by kind" do
    visit accounts_path

    # Scope to the page content so the sidebar (which renders the same kind
    # headings) can't make these assertions pass on its own.
    within "main" do
      assert_text "Assets"
      assert_text "Liabilities"
      assert_text "Expenses"
      assert_text "Revenues"
      assert_no_text "Equities" # user one has no equity accounts
    end
  end

  test "account rows show color-coded balances" do
    accounts(:asset_account).update_column(:balance_minor, 12345)
    accounts(:liability_account).update_column(:balance_minor, -5000)

    visit accounts_path

    within row_for(accounts(:asset_account)) do
      assert_selector ".account__balance--positive"
      assert_text "$123.45"
    end
    within row_for(accounts(:liability_account)) do
      assert_selector ".account__balance--negative"
    end
  end

  test "account rows show linked source badges" do
    visit accounts_path

    within row_for(accounts(:linked_asset)) do
      assert_text "SimpleFIN"
    end
    within row_for(accounts(:lunchflow_linked_asset)) do
      assert_text "Lunch Flow"
    end
  end

  test "account rows order source badges like the integrations page (SimpleFIN first)" do
    account = accounts(:linked_asset) # already carries a SimpleFIN source
    AccountSource.create!(account: account, sourceable: lunchflow_accounts(:unlinked_one))

    visit accounts_path

    within row_for(account) do
      labels = all(".source-badge").map(&:text)
      assert_equal [ "SimpleFIN", "Lunch Flow" ], labels
    end
  end

  test "unlinked asset and liability rows offer a Link action" do
    visit accounts_path

    within row_for(accounts(:unlinked_liability)) do
      assert_text "Not linked"
      assert_link "Link", exact: true
    end

    within row_for(accounts(:linked_asset)) do
      assert_no_link "Link", exact: true # account name "Linked Asset" contains "Link"
    end
  end

  test "expense and revenue groups drop the Sources column, since they can't be linked" do
    visit accounts_path

    within row_for(accounts(:expense_account)) do
      assert_no_text "Not linked"
      assert_no_link "Link", exact: true
      assert_no_selector ".source-badge"
    end

    # The column header is gone for these groups but stays for linkable ones.
    within find("section.accounts-group", text: "Expenses") do
      within(".row.header") { assert_no_text "Sources" }
    end
    within find("section.accounts-group", text: "Assets") do
      within(".row.header") { assert_text "Sources" }
    end
  end

  test "clicking an account name opens its detail page" do
    account = accounts(:unlinked_liability)
    visit accounts_path

    within row_for(account) do
      click_link account.name
    end

    assert_current_path account_path(account)
  end

  test "the Transactions action opens the account's transactions" do
    account = accounts(:unlinked_liability)
    visit accounts_path

    within row_for(account) do
      click_link "Transactions"
    end

    assert_current_path account_transactions_path(account)
  end

  test "the Edit action opens the account edit form" do
    account = accounts(:unlinked_liability)
    visit accounts_path

    within row_for(account) do
      click_link "Edit"
    end

    assert_current_path edit_account_path(account)
  end

  test "Delete is hidden for accounts that still have transactions" do
    visit accounts_path

    within row_for(accounts(:asset_account)) do
      assert_no_button "Delete"
    end
  end

  test "deleting an account with no transactions removes it from the index and sidebar" do
    account = Account.create!(user: @user, currency: currencies(:usd), name: "Index Delete Probe", kind: :asset)
    visit accounts_path

    row = row_for(account)
    sidebar_item = "##{ActionView::RecordIdentifier.dom_id(account, :sidebar_item)}"
    assert_selector row

    within(row) do
      accept_confirm do
        click_button "Delete"
      end
    end

    assert_text "Account was successfully destroyed."
    assert_no_selector row
    assert_no_selector sidebar_item
  end

  test "shows a friendly empty state when there are no accounts" do
    empty_user = User.create!(email: "empty@example.com", password: "password123")

    accept_confirm { click_link "Logout" }
    assert_no_link "Logout"

    sign_in_as(empty_user)
    visit accounts_path

    assert_text "No accounts yet"
    assert_link "New account"
    assert_link "Go to Integrations"
  end

  test "filtering, selecting all shown, and combining both kinds as income" do
    lunch, pizza = create_party_accounts
    adjustment = Account.create!(user: @user, name: "ADJUSTMENT SAMPLE PERS", kind: :revenue, currency: currencies(:usd))

    visit accounts_path
    within("main") { assert_no_button "Select all" }

    fill_in "Filter accounts", with: "person sample"
    assert_no_selector row_for(accounts(:expense_account))
    assert_no_selector row_for(adjustment)
    within("main") { assert_no_selector "h2", text: "Assets" }
    click_button "Select all 2 shown"
    assert_button "Deselect all 2 shown"

    # The selection outlives the filter.
    fill_in "Filter accounts", with: "adjustment"
    within(".selection-bar") { assert_text "2 accounts selected, 2 hidden by the filter" }
    toggle_select(adjustment)
    within(".selection-bar") { click_button "Combine" }

    within ".selection-confirmation" do
      assert_text "3 accounts selected, 2 hidden by the filter"
      assert_field "Name", with: "Sample Person Mobile Payment"
      assert_checked_field "Keep as income"
      assert_field "Use for future imports", disabled: true
      assert_text "3 accounts become 2, with 2 transactions."
      fill_in "Name", with: "Sample Person"
      click_button "Combine accounts"
    end

    assert_text "3 accounts combined into Sample Person."
    assert_field "Filter accounts", with: ""
    within("main") { assert_link "Sample Person", exact: true, count: 2 }
    assert_equal %w[ expense revenue ], @user.accounts.where(name: "Sample Person").order(:kind).pluck(:kind)
    assert_not Account.exists?(adjustment.id)
    assert_equal [ lunch.id, pizza.id ], @user.accounts.where(name: "Sample Person").order(:kind).pluck(:id)
  end

  test "combining as refunds adds an import rule" do
    lunch, pizza = create_party_accounts

    visit accounts_path
    toggle_select(lunch)
    toggle_select(pizza)
    within(".selection-bar") { click_button "Combine" }

    within ".selection-confirmation" do
      choose "Treat as refunds"
      assert_text "2 accounts become 1, with 2 transactions."
      assert_checked_field "Use for future imports"
      fill_in "Name", with: "Sample Person"
      assert_field "When the description contains", with: "Sample Person"
      click_button "Combine accounts"
    end

    assert_text "2 accounts combined into Sample Person."
    assert_no_selector row_for(pizza)
    within(row_for(lunch)) { assert_text "$18.00" } # $25.00 paid - $7.00 back
    assert_equal lunch, @user.import_rules.find_by!(match_pattern: "Sample Person").account
  end

  test "a refused combine keeps the panel and selection" do
    lunch, pizza = create_party_accounts

    visit accounts_path
    toggle_select(lunch)
    toggle_select(pizza)
    within(".selection-bar") { click_button "Combine" }

    within ".selection-confirmation" do
      fill_in "Name", with: "Expense Account"
      click_button "Combine accounts"
      assert_text "Another expense account is already named “Expense Account”."

      fill_in "Name", with: "Sample Person"
      click_button "Combine accounts"
    end
    assert_text "2 accounts combined into Sample Person."
  end

  test "the combine panel follows the selection behind it" do
    lunch, pizza = create_party_accounts

    visit accounts_path
    toggle_select(lunch)
    toggle_select(accounts(:expense_account))
    within(".selection-bar") { click_button "Combine" }
    within ".selection-confirmation" do
      assert_no_text "Money in"
      assert_unchecked_field "Use for future imports"
      assert_text "New money in will count as a refund"
    end

    toggle_behind_panel(pizza)
    within(".selection-confirmation") { assert_text "Money in" }

    toggle_behind_panel(pizza)
    toggle_behind_panel(lunch)
    assert_no_selector ".selection-confirmation"
    within(".selection-bar") { assert_text "Select two or more accounts to combine" }
  end

  test "accounts in different currencies can't be combined" do
    euro = Account.create!(user: @user, name: "Sample Vendor", kind: :expense, currency: currencies(:eur))

    visit accounts_path
    toggle_select(euro)
    toggle_select(accounts(:expense_account))

    within ".selection-bar" do
      assert_text "Selected accounts must use the same currency"
      assert_button "Combine", disabled: true
    end
  end

  test "the filter says when nothing matches" do
    visit accounts_path
    fill_in "Filter accounts", with: "nothing like this"

    assert_text "No matching accounts"
    assert_no_selector ".accounts-group"
  end

  test "an expense account's edit page leads to similar accounts" do
    lunch, pizza = create_party_accounts

    visit edit_account_path(lunch)
    click_link "Combine with similar accounts"

    assert_field "Filter accounts", with: "Sample Person"
    assert_selector row_for(lunch)
    assert_selector row_for(pizza)
    assert_no_selector row_for(accounts(:expense_account))

    visit edit_account_path(accounts(:asset_account))
    assert_no_link "Combine with similar accounts"
  end

  test "restoring a checked selection on reconnect shows the selection bar" do
    keeper = accounts(:expense_account)
    duplicate = Account.create!(user: @user, name: "Duplicate Expense", kind: :expense, currency: currencies(:usd))

    visit accounts_path

    # Reproduce a browser reload restoring checkbox state: live-check the boxes without firing a
    # change event, then make Stimulus tear down and reconnect the controller. connect() must
    # re-derive the selection from the already-checked boxes so the bar reappears on its own.
    page.execute_script(<<~JS, keeper.id, duplicate.id)
      document.querySelector("input.selection-checkbox[data-account-id='" + arguments[0] + "']").checked = true
      document.querySelector("input.selection-checkbox[data-account-id='" + arguments[1] + "']").checked = true
      window.__selectionWrapper = document.querySelector("[data-controller='accounts--selection']")
      window.__selectionWrapper.removeAttribute("data-controller")
    JS
    page.execute_script("window.__selectionWrapper.setAttribute('data-controller', 'accounts--selection')")

    within ".selection-bar" do
      assert_text "2 accounts selected"
    end
  end

  test "the cleanup affordance is hidden when there are no empty accounts" do
    # users(:one)'s expense_account and revenue_account both carry fixture transactions.
    visit accounts_path

    within "main" do
      assert_no_button "Clean up"
    end
  end

  test "single-click cleanup deletes all empty expense and revenue accounts" do
    empty_expense = Account.create!(user: @user, name: "Stale Vendor", kind: :expense, currency: currencies(:usd))
    empty_revenue = Account.create!(user: @user, name: "Stale Income", kind: :revenue, currency: currencies(:usd))

    visit accounts_path
    assert_selector row_for(empty_expense)

    click_button "Clean up 2 empty accounts"

    within ".selection-confirmation" do
      assert_text "2 empty expense/revenue accounts will be permanently deleted."
      assert_text "asset, liability, and equity accounts are never touched"
      assert_text "any account used by an import rule"
      assert_text "Stale Vendor"
      assert_text "Stale Income"
      click_button "Delete empty accounts"
    end

    assert_text "Deleted 2 empty accounts."
    assert_no_selector row_for(empty_expense)
    assert_no_selector row_for(empty_revenue)
    within "main" do
      assert_no_button "Clean up"
    end
  end

  test "changing the selection closes the cleanup confirmation" do
    Account.create!(user: @user, name: "Stale Vendor", kind: :expense, currency: currencies(:usd))
    other = Account.create!(user: @user, name: "Sample Vendor", kind: :expense, currency: currencies(:usd))
    Transaction.create!(user: @user, src_account: accounts(:asset_account), dest_account: other, amount_minor: 100, currency: currencies(:usd), transacted_at: 1.day.ago)

    visit accounts_path
    click_button "Clean up 1 empty account"
    assert_text "will be permanently deleted"
    fill_in "Filter accounts", with: "Sample"
    click_button "Select all 1 shown"

    assert_no_selector ".selection-confirmation"
    within(".selection-bar") { assert_text "2 accounts selected" }
  end

  test "opening the cleanup confirmation closes the combine panel" do
    Account.create!(user: @user, name: "Stale Vendor", kind: :expense, currency: currencies(:usd))

    visit accounts_path
    toggle_select(accounts(:expense_account))
    toggle_select(accounts(:revenue_account))
    within(".selection-bar") { click_button "Combine" }
    assert_button "Combine accounts"
    click_button "Clean up 1 empty account"

    assert_text "will be permanently deleted"
    assert_no_button "Combine accounts"
  end

  test "canceling the cleanup confirmation keeps the empty accounts" do
    empty_expense = Account.create!(user: @user, name: "Stale Vendor", kind: :expense, currency: currencies(:usd))
    empty_revenue = Account.create!(user: @user, name: "Stale Income", kind: :revenue, currency: currencies(:usd))

    visit accounts_path
    click_button "Clean up 2 empty accounts"

    within ".selection-confirmation" do
      click_button "Cancel"
    end

    assert_no_selector ".selection-confirmation"
    assert_selector row_for(empty_expense)
    assert_selector row_for(empty_revenue)
  end

  test "the selection bar Delete removes manually checked empty accounts" do
    empty_expense = Account.create!(user: @user, name: "Stale Vendor", kind: :expense, currency: currencies(:usd))

    visit accounts_path
    toggle_select(empty_expense)

    within ".selection-bar" do
      assert_text "1 account selected"
      click_button "Delete"
    end

    within ".selection-confirmation" do
      assert_text "1 empty expense/revenue account will be permanently deleted."
      click_button "Delete empty accounts"
    end

    assert_text "Deleted 1 empty account."
    assert_no_selector row_for(empty_expense)
  end

  test "the selection bar Delete stays hidden when a checked account still has transactions" do
    visit accounts_path
    toggle_select(accounts(:expense_account)) # carries a fixture transaction

    within ".selection-bar" do
      assert_text "1 account selected"
      assert_no_button "Delete"
    end
  end

  test "the cleanup affordance excludes import-rule targets" do
    cleanable = Account.create!(user: @user, name: "Stale Vendor", kind: :expense, currency: currencies(:usd))
    rule_target = Account.create!(user: @user, name: "Coffee", kind: :expense, currency: currencies(:usd))
    ImportRule.create!(user: @user, account: rule_target, match_pattern: "Coffee Shop", match_type: :contains, priority: 0)

    visit accounts_path

    # Only the rule-free empty account is offered; the rule target is an in-use mapping, not clutter.
    click_button "Clean up 1 empty account"
    within ".selection-confirmation" do
      assert_text "Stale Vendor"
      assert_no_text "Coffee"
      click_button "Delete empty accounts"
    end

    assert_text "Deleted 1 empty account."
    assert_no_selector row_for(cleanable)
    assert_selector row_for(rule_target)
  end

  private

  def create_party_accounts
    lunch = Account.create!(user: @user, name: "Sample Person Mobile Payment 🍔", kind: :expense, currency: currencies(:usd))
    pizza = Account.create!(user: @user, name: "Sample Person Mobile Payment 🍕", kind: :revenue, currency: currencies(:usd))
    Transaction.create!(user: @user, src_account: accounts(:asset_account), dest_account: lunch, amount_minor: 2500, currency: currencies(:usd), transacted_at: 1.day.ago)
    Transaction.create!(user: @user, src_account: pizza, dest_account: accounts(:asset_account), amount_minor: 700, currency: currencies(:usd), transacted_at: 1.day.ago)
    [ lunch, pizza ]
  end

  def row_for(account)
    "##{ActionView::RecordIdentifier.dom_id(account)}"
  end

  def toggle_select(account)
    find("input.selection-checkbox[data-account-id='#{account.id}']").click
  end

  # The open panel covers the foot of the window, so bring the last rows above it first.
  def toggle_behind_panel(account)
    page.scroll_to(:bottom)
    toggle_select(account)
  end
end
