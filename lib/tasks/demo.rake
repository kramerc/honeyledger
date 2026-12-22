namespace :demo do
  # The prerequisite reads the environment recorded in the database itself, so
  # a development shell pointed at a production database is refused too.
  desc "Create the demo user with sample accounts, transactions, and positions, or reset it (development only)"
  task seed: "db:check_protected_environments" do
    require Rails.root.join("lib/dev/demo_data").to_s

    begin
      user = DemoData.seed
    rescue DemoData::Error => error
      abort error.message
    end

    puts "Demo user ready: #{DemoData::EMAIL} / #{DemoData::PASSWORD}"
    user.accounts.in_sidebar.includes(:currency).order(:kind, :name).each do |account|
      puts format("  %-22s %12.2f %s", account.name, account.balance_minor.to_d / (10**account.currency.decimal_places), account.currency.code)
    end
  end
end
