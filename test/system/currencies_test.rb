require "application_system_test_case"

class CurrenciesTest < ApplicationSystemTestCase
  setup do
    @currency = currencies(:usd)
    sign_in_as(users(:one))
  end

  test "currencies are listed from the sidebar without a way to add one" do
    click_link "Currencies"

    assert_selector "h1", text: "Currencies"
    within "##{dom_id(@currency)}" do
      assert_text "US Dollar"
    end
    assert_no_link "New currency"
  end

  test "a currency page shows its details without edit or delete controls" do
    visit currency_path(@currency)

    within "##{dom_id(@currency)}" do
      assert_text "US Dollar"
      assert_text "USD"
    end
    assert_no_link "Edit this currency"
    assert_no_button "Destroy this currency"

    click_link "Back to currencies"
    assert_current_path currencies_path
  end
end
