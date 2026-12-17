# frozen_string_literal: true

require "test_helper"
require Rails.root.join("config", "mail_delivery").to_s

class MailDeliveryTest < ActiveSupport::TestCase
  test "links point at the placeholder host over https when APP_HOST is unset" do
    assert_equal({ host: "example.com", protocol: "https" }, MailDelivery.default_url_options({}))
  end

  test "links point at APP_HOST when it is set" do
    assert_equal({ host: "ledger.example.org", protocol: "https" },
      MailDelivery.default_url_options("APP_HOST" => "ledger.example.org"))
  end

  test "SMTP without APP_HOST fails at boot" do
    error = assert_raises(MailDelivery::ConfigurationError) do
      MailDelivery.default_url_options("SMTP_ADDRESS" => "smtp.example.org")
    end
    assert_match "APP_HOST", error.message

    assert_raises(MailDelivery::ConfigurationError) do
      MailDelivery.default_url_options("SMTP_ADDRESS" => "smtp.example.org", "APP_HOST" => " ")
    end
  end

  test "SMTP with APP_HOST links to APP_HOST" do
    assert_equal({ host: "ledger.example.org", protocol: "https" },
      MailDelivery.default_url_options("SMTP_ADDRESS" => "smtp.example.org", "APP_HOST" => "ledger.example.org"))
  end

  test "MAILER_FROM is the From address, blank meaning unset" do
    assert_equal "Ledger <ledger@example.org>", MailDelivery.mailer_from("MAILER_FROM" => "Ledger <ledger@example.org>")
    assert_nil MailDelivery.mailer_from("MAILER_FROM" => " ")
    assert_nil MailDelivery.mailer_from({})
  end

  test "no SMTP settings without SMTP_ADDRESS" do
    assert_nil MailDelivery.smtp_settings({})
    assert_nil MailDelivery.smtp_settings("SMTP_ADDRESS" => " ", "SMTP_USERNAME" => "user")
  end

  test "port 587 by default, requiring STARTTLS" do
    settings = MailDelivery.smtp_settings("SMTP_ADDRESS" => "smtp.example.org")

    assert_equal({ address: "smtp.example.org", port: 587, tls: false, enable_starttls: true }, settings)
  end

  test "port 465 uses implicit TLS instead of STARTTLS" do
    settings = MailDelivery.smtp_settings("SMTP_ADDRESS" => "smtp.example.org", "SMTP_PORT" => "465")

    assert_equal 465, settings[:port]
    assert_equal true, settings[:tls]
    assert_equal false, settings[:enable_starttls]
  end

  test "a leading zero in SMTP_PORT is decimal, not octal" do
    settings = MailDelivery.smtp_settings("SMTP_ADDRESS" => "smtp.example.org", "SMTP_PORT" => "0465")

    assert_equal 465, settings[:port]
    assert_equal true, settings[:tls]
    assert_equal 587, MailDelivery.smtp_settings("SMTP_ADDRESS" => "smtp.example.org", "SMTP_PORT" => "0587")[:port]
  end

  test "a blank SMTP_PORT falls back to 587" do
    assert_equal 587, MailDelivery.smtp_settings("SMTP_ADDRESS" => "smtp.example.org", "SMTP_PORT" => "")[:port]
  end

  test "a non-numeric SMTP_PORT fails at boot" do
    assert_raises(ArgumentError) do
      MailDelivery.smtp_settings("SMTP_ADDRESS" => "smtp.example.org", "SMTP_PORT" => "smtp")
    end
    assert_raises(ArgumentError) do
      MailDelivery.smtp_settings("SMTP_ADDRESS" => "smtp.example.org", "SMTP_PORT" => "0x1d1")
    end
  end

  test "credentials enable PLAIN authentication" do
    settings = MailDelivery.smtp_settings(
      "SMTP_ADDRESS" => "smtp.example.org",
      "SMTP_USERNAME" => "user@example.org",
      "SMTP_PASSWORD" => "app-password"
    )

    assert_equal "user@example.org", settings[:user_name]
    assert_equal "app-password", settings[:password]
    assert_equal :plain, settings[:authentication]
  end

  test "no authentication without a username" do
    settings = MailDelivery.smtp_settings("SMTP_ADDRESS" => "smtp.example.org", "SMTP_USERNAME" => "")

    assert_not settings.key?(:user_name)
    assert_not settings.key?(:authentication)
  end
end
