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
end
