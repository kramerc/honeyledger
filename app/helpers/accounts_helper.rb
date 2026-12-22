module AccountsHelper
  # Queried from the sidebar partial itself, so it runs exactly when the layout
  # renders. The request format can't predict that: "Accept: */*" gets HTML too.
  def sidebar_accounts_by_kind
    current_user.accounts.in_sidebar.includes(:currency).order(:kind, :name).group_by(&:kind)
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
