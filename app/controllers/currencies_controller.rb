# Currencies are reference data shared by every user, so the web app and JSON
# API only read them. The operator manages them through db/seeds.rb or the
# Rails console.
class CurrenciesController < ApplicationController
  # GET /currencies or /currencies.json
  def index
    @currencies = Currency.all
  end

  # GET /currencies/1 or /currencies/1.json
  def show
    @currency = Currency.find(params.expect(:id))
  end
end
