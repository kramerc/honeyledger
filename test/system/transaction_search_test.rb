require "application_system_test_case"

class TransactionSearchTest < ApplicationSystemTestCase
  setup do
    sign_in_as(users(:one))
  end

  test "the summary includes unloaded pages and keeps currencies separate" do
    transactions(:two).update_columns(currency_id: currencies(:eth).id, amount_minor: 10**20 + 1)
    resize_viewport(390, 260)
    Transaction::Page.stub(:size, 1) do
      visit transactions_path(q: "Asset Account")
      assert_no_text "Salary Deposit", wait: 0
      within("#transaction_search_summary") do
        assert_text "2 matches"
        assert_text "Gross ledger amounts"
        assert_text "Ξ100.000000000000000001 ETH (1)"
        assert_text "$50.00 USD (1)"
      end
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
    end
  end

  test "changing an amount and deleting through the row menu refresh the same summary" do
    visit transactions_path(q: "Grocery")
    within("#transaction_#{transactions(:one).id}") do
      find(".description-cell .cell-edit").click
      fill_in "transaction[amount]", with: "20.01"
      click_button "Save"
    end
    assert_selector "#transaction_search_summary", text: "$20.01 USD"
    find("button[aria-label='Transaction actions']").click
    accept_confirm("Delete this transaction?") { click_link "Delete" }
    assert_selector "#transaction_search_summary", exact_text: "0 matches"
  end

  test "going back to an earlier search after an edit shows the edited amount" do
    visit transactions_path(q: "Grocery")
    assert_selector "#transaction_search_summary", text: "$50.00 USD"
    fill_in "Search transactions", with: "Asset Account"
    find_field("Search transactions").send_keys(:enter)
    assert_selector "#transaction_search_summary", text: "$2,550.00 USD"
    within("#transaction_#{transactions(:one).id}") do
      find(".description-cell .cell-edit").click
      fill_in "transaction[amount]", with: "20.01"
      click_button "Save"
    end
    assert_selector "#transaction_search_summary", text: "$2,520.01 USD"

    page.go_back
    assert_current_path transactions_path(q: "Grocery")
    assert_selector "#transaction_search_summary", normalize_ws: true, text: "1 match Gross ledger amounts $20.01 USD"
    assert_selector "#transaction_#{transactions(:one).id}", text: "$20.01"
  end

  test "back from a standalone edit reloads the search rows and gross amount" do
    purchase = transactions(:one)
    visit transactions_path(q: "Grocery")
    assert_selector "#transaction_search_summary", text: "$50.00 USD"

    # A Turbo visit caches the search for restoration on Back.
    page.execute_script("Turbo.visit(arguments[0])", transaction_path(purchase))
    assert_current_path transaction_path(purchase)
    assert_no_selector "#transactions"
    find(".transaction .description-cell .cell-edit").click
    fill_in "transaction[amount]", with: "20.01", fill_options: { clear: :backspace }
    click_button "Save"
    assert_selector ".transaction .row.show", text: "$20.01"

    page.go_back
    assert_current_path transactions_path(q: "Grocery")
    assert_selector "#transaction_search_summary", text: "$20.01 USD"
    assert_selector "#transaction_#{purchase.id}", text: "$20.01"
  end

  test "refreshed totals keep the account and excluded filters" do
    account = accounts(:asset_account)
    TransactionSource.create!(ledger_transaction: transactions(:one), sourceable: simplefin_transactions(:transaction_one))
    # Matches the search but belongs to another account.
    transactions(:one).dup.update!(src_account: accounts(:linked_asset), description: "Account elsewhere")

    visit account_transactions_path(account, q: "Account")
    assert_selector "#transaction_search_summary", normalize_ws: true, text: "2 matches Gross ledger amounts $2,550.00 USD"
    find("#transaction_#{transactions(:one).id} .selection-checkbox").click
    click_button "Exclude"
    assert_selector "#transaction_search_summary", normalize_ws: true, text: "1 match Gross ledger amounts $2,500.00 USD"

    visit account_transactions_path(account, q: "Account", show_excluded: 1)
    assert_selector "#transaction_search_summary", normalize_ws: true, text: "2 matches Gross ledger amounts $2,550.00 USD"
    within("#transaction_#{transactions(:two).id}") do
      find(".description-cell .cell-edit").click
      fill_in "transaction[amount]", with: "100"
      click_button "Save"
    end
    assert_selector "#transaction_search_summary", normalize_ws: true, text: "2 matches Gross ledger amounts $150.00 USD"
  end

  test "searching imported wording shows the renamed ledger row and respects exclusions" do
    purchase = transactions(:one)
    purchase.transaction_sources.create!(sourceable: simplefin_transactions(:transaction_one))
    purchase.update!(description: "Renamed payment")
    transactions(:two).transaction_sources.create!(sourceable: simplefin_transactions(:transaction_two))
    transactions(:two).update_columns(excluded_at: Time.current)

    visit transactions_path(q: "unmatched")
    assert_text "No matching transactions"
    fill_in "Search transactions", with: "Test Transaction"
    assert_current_path transactions_path(q: "Test Transaction")
    assert_no_text "Salary Deposit"
    assert_equal [ "Renamed payment" ], all("#transactions .description-cell", count: 1).map(&:text)
    assert_selector "#transaction_search_summary", normalize_ws: true, text: "1 match Gross ledger amounts $50.00 USD"
    click_link "Show excluded transactions"
    assert_text "Salary Deposit"
  end

  test "typing filters the full list, resets selection and preserves a draft" do
    visit transactions_path
    fill_in "transaction[description]", with: "Draft / payment"
    find("#transaction_#{transactions(:one).id} .selection-checkbox").click
    assert_text "1 transaction selected"
    find("body").send_keys("/")
    assert_selector "input[name=q]:focus"
    find_field("Search transactions").send_keys("gro", :backspace, :backspace, :backspace, "salary")
    assert_current_path transactions_path(q: "salary")
    assert_text "Salary Deposit"
    assert_no_text "Grocery Store"
    assert_no_text "1 transaction selected"
    assert_field "transaction[description]", with: "Draft / payment"
    assert_selector "a[href*='show_excluded=1'][href*='q=salary']", text: "Show excluded transactions"

    find_field("Search transactions").send_keys(:escape)
    assert_current_path transactions_path
    assert_text "Grocery Store"
    assert_selector "turbo-frame#transactions[complete]:not([busy])", visible: :all
    page.go_back
    assert_current_path transactions_path(q: "salary")
    assert_no_text "Grocery Store"
    assert_field "Search transactions", with: "salary"
  end

  test "editing the only match removes it and clearing keeps the account" do
    account = accounts(:asset_account)
    visit account_transactions_path(account)
    fill_in "Search transactions", with: "Grocery"
    find_field("Search transactions").send_keys(:enter)
    assert_current_path account_transactions_path(account, q: "Grocery")
    assert_selector "#transaction_search_summary", normalize_ws: true, text: "1 match Gross ledger amounts $50.00 USD"
    within("#transaction_#{transactions(:one).id}") do
      find(".selection-checkbox").click
      find(".description-cell .cell-edit").click
      fill_in "transaction[description]", with: "Renamed payment"
      click_button "Save"
    end
    assert_text "No matching transactions"
    assert_selector "#transaction_search_summary", exact_text: "0 matches"
    assert_no_text "1 transaction selected"
    click_link "Clear search"
    assert_current_path account_transactions_path(account)
    assert_text "Renamed payment"
    assert_no_selector "#transaction_search_summary"
  end

  test "a delayed create cannot insert into a different search" do
    visit transactions_path(q: "Alpha")
    fill_in "transaction[description]", with: "Alpha payment"
    pick_account accounts(:asset_account).name, from: "From"
    pick_account accounts(:expense_account).name, from: "To"
    fill_in "transaction[amount]", with: "12.34"

    # Hold only the response, after the database write. Searches can run freely.
    page.execute_script(<<~JS)
      const originalFetch = window.fetch
      window.fetch = async (...args) => {
        const response = await originalFetch(...args)
        if (args[1]?.method?.toUpperCase() === "POST" && new URL(response.url).pathname === "/transactions") {
          window.fetch = originalFetch
          await new Promise(resolve => { window.releaseCreate = resolve })
        }
        return response
      }
    JS
    click_button "Create"
    assert_selector("body") { page.evaluate_script("typeof window.releaseCreate === 'function'") }
    fill_in "Search transactions", with: "Beta"
    find_field("Search transactions").send_keys(:enter)
    assert_current_path transactions_path(q: "Beta")
    assert_selector "turbo-frame#transactions[complete]:not([busy])", visible: :all
    page.execute_script("window.releaseCreate()")
    assert_field "transaction[description]", with: ""
    assert_text "No matching transactions"
    assert_no_text "Alpha payment"
  end

  test "created rows only enter a matching search and keep their sort position" do
    visit transactions_path(q: "Grocery")
    [ "Other payment", "Grocery purchase" ].each do |description|
      fill_in "transaction[description]", with: description
      pick_account accounts(:asset_account).name, from: "From"
      pick_account accounts(:expense_account).name, from: "To"
      fill_in "transaction[amount]", with: "12.34"
      click_button "Create"
      assert_field "transaction[description]", with: ""
    end

    assert_selector "#transaction_search_summary", normalize_ws: true, text: "2 matches Gross ledger amounts $62.34 USD"
    assert_selector "#transactions .transaction", count: 2
    assert_equal [ "Grocery purchase", "Grocery Store" ], all("#transactions .description-cell").map(&:text)
  end

  test "a bulk merge removes the originals and only shows a matching result" do
    transactions(:one).update!(description: "Pair out")
    transactions(:two).update!(description: "Pair in", dest_account: accounts(:linked_asset),
      amount_minor: transactions(:one).amount_minor)
    visit transactions_path(q: "Pair")
    all("#transactions .selection-checkbox", count: 2).each(&:click)
    click_button "Merge into Transfer"
    fill_in "merge_description", with: "Internal movement"
    click_button "Confirm Merge"
    assert_text "No matching transactions"
    assert_selector "#transaction_search_summary", exact_text: "0 matches"
    click_link "Clear search"
    assert_text "Internal movement"
    assert_no_text "Pair out"
  end

  test "phone search retains the excluded setting across lazy pages and clearing" do
    resize_viewport(390, 700)
    transactions(:two).update_columns(excluded_at: Time.current)
    Transaction::Page.stub(:size, 1) do
      visit transactions_path(q: "Asset Account", show_excluded: 1)
      assert_text "Grocery Store"
      assert_text "Salary Deposit"
      assert page.evaluate_script("document.documentElement.scrollWidth <= window.innerWidth")
      fill_in "Search transactions", with: "unmatched"
      assert_text "No matching transactions"
      click_link "Clear search"
      assert_current_path transactions_path(show_excluded: 1)
      assert_text "Salary Deposit"
    end
  end
end
