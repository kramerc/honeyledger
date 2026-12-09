# Remembers that a refresh was asked for, so the dashboard and Integrations
# page can show "Refresh queued" until the job records its run, and tells
# those pages to reload themselves once it has.
module RefreshTrackable
  extend ActiveSupport::Concern

  # A job that dies before writing refreshed_at would otherwise hide the
  # refresh button for good; after this long it comes back. An open page
  # reloads itself at that moment (refresh_queued_until), since no broadcast
  # will arrive.
  QUEUED_FOR = 15.minutes

  included do
    after_update_commit :broadcast_connections_refresh, if: :saved_change_to_refreshed_at?
  end

  # Skips validations and callbacks, and leaves updated_at alone so a
  # never-refreshed connection's staleness is still measured from its last
  # real change.
  def mark_refresh_requested
    update_column(:refresh_requested_at, Time.current)
  end

  def refresh_queued?
    refresh_queued_until.present?
  end

  # When the queued state lapses if the job never records its run; nil when
  # no refresh is waiting.
  def refresh_queued_until
    return if refresh_requested_at.nil?
    return if refreshed_at.present? && refreshed_at >= refresh_requested_at

    expires_at = refresh_requested_at + QUEUED_FOR
    expires_at if expires_at > Time.current
  end

  # Reloads the user's open dashboard and Integrations pages. Also sent once
  # an import job has booked a refresh's transactions, which happens after
  # refreshed_at is written and changes net worth and recent activity.
  def broadcast_connections_refresh
    broadcast_refresh_later_to(user, :connections)
  end
end
