require "test_helper"

class ApplicationMailerTest < ActionMailer::TestCase
  test "sends from the placeholder address when no From address is configured" do
    with_mailer_from(nil) do
      assert_equal [ "from@example.com" ], PasswordsMailer.reset(users(:one)).from
    end
  end

  test "sends from the configured address" do
    with_mailer_from("Ledger <ledger@example.org>") do
      mail = PasswordsMailer.reset(users(:one))

      assert_equal [ "ledger@example.org" ], mail.from
      assert_equal "Ledger <ledger@example.org>", mail[:from].to_s
    end
  end

  test "treats a blank configured address as unset" do
    with_mailer_from("  ") do
      assert_equal [ "from@example.com" ], PasswordsMailer.reset(users(:one)).from
    end
  end

  test "ignores MAILER_FROM outside production" do
    with_env("MAILER_FROM" => "Ledger <ledger@example.org>") do
      assert_equal [ "from@example.com" ], PasswordsMailer.reset(users(:one)).from
    end
  end

  private

  def with_env(values)
    original = ENV.to_h.slice(*values.keys)
    values.each { |name, value| ENV[name] = value }
    yield
  ensure
    values.each_key { |name| ENV[name] = original[name] }
  end

  def with_mailer_from(value)
    original = Rails.configuration.x.mailer_from
    Rails.configuration.x.mailer_from = value
    yield
  ensure
    Rails.configuration.x.mailer_from = original
  end
end
