require "test_helper"

class RefreshTrackableTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include ActionCable::TestHelper
  include Turbo::Streams::StreamName

  setup do
    @connection = blockchain_connections(:xpub_wallet)
    @connection.update_columns(refreshed_at: 2.days.ago, refresh_requested_at: nil)
  end

  test "refresh records the request and enqueues the job" do
    freeze_time do
      assert_enqueued_with(job: Blockchain::RefreshJob, args: [ @connection.id ]) do
        @connection.refresh
      end

      assert_equal Time.current, @connection.reload.refresh_requested_at
      assert @connection.refresh_queued?
    end
  end

  test "each connection kind records the request when refreshed" do
    [ users(:one).simplefin_connection, users(:one).lunchflow_connection ].each do |connection|
      connection.update_columns(refreshed_at: 2.days.ago, refresh_requested_at: nil)

      connection.refresh

      assert connection.reload.refresh_queued?, "#{connection.class} should read as queued"
    end
  end

  test "recording a request leaves updated_at alone" do
    assert_no_changes -> { @connection.reload.updated_at } do
      @connection.mark_refresh_requested
    end
  end

  test "is not queued when no refresh was requested" do
    assert_not @connection.refresh_queued?
  end

  test "is not queued once the job has recorded a run after the request" do
    @connection.mark_refresh_requested
    @connection.update!(refreshed_at: 1.second.from_now)

    assert_not @connection.refresh_queued?
  end

  test "is queued when a never-refreshed connection's refresh was requested" do
    @connection.update_columns(refreshed_at: nil)
    @connection.mark_refresh_requested

    assert @connection.refresh_queued?
  end

  test "stops reading as queued after the timeout, in case the job died" do
    @connection.mark_refresh_requested

    travel RefreshTrackable::QUEUED_FOR + 1.second do
      assert_not @connection.refresh_queued?
    end
  end

  test "refresh_queued_until is when the queued state lapses, and nil when nothing waits" do
    assert_nil @connection.refresh_queued_until

    freeze_time do
      @connection.mark_refresh_requested
      assert_equal Time.current + RefreshTrackable::QUEUED_FOR, @connection.refresh_queued_until

      @connection.update!(refreshed_at: Time.current)
      assert_nil @connection.refresh_queued_until
    end
  end

  test "a recorded run tells the user's connection pages to reload" do
    stream = stream_name_from([ @connection.user, :connections ])

    perform_enqueued_jobs do
      assert_broadcasts(stream, 1) do
        @connection.update!(refreshed_at: Time.current)
      end
    end
  end

  test "other changes do not reload the user's connection pages" do
    stream = stream_name_from([ @connection.user, :connections ])

    perform_enqueued_jobs do
      assert_no_broadcasts(stream) do
        @connection.update!(name: "Renamed wallet")
      end
    end
  end
end
