module AccountsHelper
  # Queried from the sidebar partial itself, so it runs exactly when the layout
  # renders. The request format can't predict that: "Accept: */*" gets HTML too.
  def sidebar_accounts_by_kind
    current_user.accounts.in_sidebar.includes(:currency).order(:kind, :name).group_by(&:kind)
  end

  # The accounts list filter that finds a party's other accounts. Imports put a memo or
  # reference at the end of the name, so only its first two words are likely shared.
  # name_was, because a rejected rename leaves the typed name on the account.
  def similar_accounts_filter(account)
    account.name_was.split.first(2).join(" ")
  end

  # One of a brokerage position's amounts, or a dash when the feed left it out.
  def position_amount(amount_minor, currency)
    return "—" if amount_minor.nil? || currency.nil?

    amount_to_currency(amount_minor, currency)
  end

  # A share count at its own precision: "10.5", "3", "0.00012345".
  def position_shares(shares)
    number_with_precision(shares, precision: shares.scale, delimiter: ",")
  end

  def account_sidebar_link(account, active_path: nil)
    target = account_transactions_path(account)
    is_active = prefix_active?(active_path, account_path(account))

    link_to target, id: dom_id(account, :sidebar_link), class: ("active" if is_active) do
      render("accounts/sidebar_link_content", account: account)
    end
  end

  def account_options(accounts)
    accounts.map do |account|
      [ account.name, account.id, { data: { currency: account.currency.code, kind: account.kind } } ]
    end
  end

  # A transaction form's From or To options: balance-sheet accounts by kind,
  # then each party once, however many of its expense and revenue accounts
  # exist. A party's option stands for the selected account if that is one of
  # its own, else its expense account; data-expense tells transactions--form
  # whether it has one. selected may be unsaved, on a rejected save.
  def transaction_account_options_for_select(accounts, selected: nil)
    parties, balance_sheet = accounts.partition(&:income_expense?)
    groups = Account.kinds.keys.filter_map do |kind|
      of_kind = balance_sheet.select { |account| account.kind == kind }
      [ kind.titleize, account_options(of_kind) ] if of_kind.any?
    end

    party_key = ->(account) { [ account.name.downcase, account.currency_id ] }
    selected_id = selected&.id
    options = parties.group_by(&party_key).map do |key, party_accounts|
      account = party_accounts.find { |candidate| candidate == selected } ||
        party_accounts.find(&:expense?) || party_accounts.first
      selected_id ||= account.id if selected&.income_expense? && party_key.call(selected) == key
      [ key, account, party_accounts.any?(&:expense?) ]
    end

    # Two parties of one name differ only in currency, so say which is which.
    shared_names = options.map { |(name, _), _, _| name }.tally.select { |_, count| count > 1 }
    options.map! do |(name, _), account, expense|
      label = shared_names.key?(name) ? "#{account.name} (#{account.currency.code})" : account.name
      [ label, account.id, { data: { currency: account.currency.code, kind: account.kind, expense: expense } } ]
    end
    groups << [ "Expense & revenue", options ] if options.any?

    grouped_options_for_select(groups, selected_id)
  end

  def grouped_account_options_for_select(accounts, groups, selected_key: nil)
    accounts_by_kind = accounts.group_by(&:kind)

    # Remove groups that don't have any accounts
    groups = groups.reject { |kind| accounts_by_kind[kind.to_s].blank? }

    grouped_options = groups.map do |kind|
      [ kind.to_s.titleize, account_options(accounts_by_kind[kind.to_s] || []) ]
    end
    grouped_options_for_select(grouped_options, selected_key)
  end
end
