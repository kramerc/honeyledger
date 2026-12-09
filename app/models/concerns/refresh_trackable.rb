# Remembers that a refresh was asked for, so the dashboard and Integrations
# page can show "Refresh queued" until the job records its run, and tells
# those pages to reload themselves once it has.
module RefreshTrackable
  extend ActiveSupport::Concern

  # A job that dies before writing refreshed_at would otherwise hide the
  # refresh button for good; after this long it comes back.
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
    return false if refresh_requested_at.nil? || refresh_requested_at < QUEUED_FOR.ago

    refreshed_at.nil? || refreshed_at < refresh_requested_at
  end

  private

    def broadcast_connections_refresh
      broadcast_refresh_later_to(user, :connections)
    end
end
