module IntegrationsHelper
  # A connection's refresh button. While a requested refresh has not run yet
  # it reads "Refresh queued" and is disabled, keeping its place in the row.
  # With a subject, the accessible name says which connection it refreshes.
  # queued_until is RefreshTrackable#refresh_queued_until: the page reloads
  # itself then, bringing the live button back if the job never reported in.
  def refresh_button(path, queued_until:, label: "Refresh", subject: nil)
    queued = queued_until.present?
    text = queued ? "Refresh queued" : label
    options = { class: "button button--small", disabled: queued }
    options[:"aria-label"] = "#{text}: #{subject}" if subject
    options[:form] = { data: { controller: "reload-at", reload_at_time_value: queued_until.iso8601 } } if queued
    button_to text, path, **options
  end

  # Opts a page into reloading itself when one of the user's connections
  # finishes a refresh (RefreshTrackable broadcasts it), so a "Refresh queued"
  # button turns back into the new result without a manual reload.
  def connection_refresh_listener
    turbo_refreshes_with method: :morph, scroll: :preserve
    turbo_stream_from current_user, :connections
  end

  # Formats the balance an aggregator reported for one of its accounts, in the
  # currency the aggregator reported it in. That can differ from the linked
  # ledger account's currency, so this deliberately avoids `ledger_currency` and
  # `balance_minor`. Falls back to the raw value and currency code when the
  # reported currency is not registered in the app.
  def aggregator_balance(aggregator_account)
    return "—" if aggregator_account.balance.blank?

    currency = Currency.find_by(code: aggregator_account.currency)
    if currency
      amount_to_currency(Minorable::Helpers.minor_from(aggregator_account.balance, currency.decimal_places), currency)
    else
      "#{aggregator_account.balance} #{aggregator_account.currency}".strip
    end
  end

  # The currency code an aggregator reported for one of its accounts. A blank
  # code is flagged rather than left empty, because it is what makes
  # `aggregator_balance` fall back to a bare number with no currency symbol.
  def aggregator_currency(aggregator_account)
    return aggregator_account.currency if aggregator_account.currency.present?

    tag.span "(missing)", class: "marker",
      title: "The aggregator did not report a currency for this account, so its balance is shown without a currency symbol."
  end
end
