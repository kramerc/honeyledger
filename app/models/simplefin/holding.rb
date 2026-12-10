# One position on a SimpleFIN account, mirrored from the account's `holdings`
# array. Simplefin::RefreshJob replaces an account's holdings as a snapshot on
# every full refresh.
class Simplefin::Holding < ApplicationRecord
  include Minorable
  include AggregatorHolding

  # market_value= and cost_basis= take the upstream decimal strings; they are
  # scaled to minor units with the holding currency's decimal places on save.
  unminorable :market_value_minor, :cost_basis_minor, with: :ledger_currency

  belongs_to :account, class_name: "Simplefin::Account"

  # The holding's own currency, or the account's when the holding has none:
  # SimpleFIN leaves `currency` blank on a holding priced in the account
  # currency. An explicit code the app doesn't know resolves to nil rather
  # than borrowing the account's scale.
  def ledger_currency
    currency.present? ? Currency.find_by(code: currency) : account&.ledger_currency
  end
end
