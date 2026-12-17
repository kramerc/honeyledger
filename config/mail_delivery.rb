# frozen_string_literal: true

# Production mail settings, read from ENV so the deployment can supply them
# from its secret store instead of Rails credentials.
#
# This is boot configuration, so it lives in config/ rather than lib/:
# config/environments/production.rb is evaluated before the autoloader exists
# and requires it directly (the same arrangement as config/worktree_database.rb).
module MailDelivery
  DEFAULT_SMTP_PORT = 587
  IMPLICIT_TLS_PORT = 465
  PLACEHOLDER_HOST = "example.com"

  # Raised at boot for a combination of variables that would send broken mail.
  class ConfigurationError < StandardError; end

  class << self
    # Host for links in mail, such as the password-reset URL. Once SMTP is
    # configured APP_HOST is required: a reset mail carries a live token, and
    # sending it in a link to the placeholder host would leak it and leave the
    # user without a working link. Without SMTP nothing is delivered, so the
    # placeholder is harmless.
    def default_url_options(env = ENV)
      host = value(env, "APP_HOST")
      if host.nil? && value(env, "SMTP_ADDRESS")
        raise ConfigurationError, "APP_HOST must be set when SMTP_ADDRESS is, or mailed links would point at #{PLACEHOLDER_HOST}"
      end

      { host: host || PLACEHOLDER_HOST, protocol: "https" }
    end

    # The From address for outgoing mail, or nil when MAILER_FROM is unset so
    # ApplicationMailer keeps its placeholder.
    def mailer_from(env = ENV)
      value(env, "MAILER_FROM")
    end

    # Action Mailer smtp_settings, or nil when SMTP_ADDRESS is unset so the
    # delivery method is left alone. Port 465 uses implicit TLS; any other port
    # requires STARTTLS, so a server that doesn't offer it fails instead of
    # receiving the password in the clear.
    def smtp_settings(env = ENV)
      address = value(env, "SMTP_ADDRESS")
      return unless address

      port = smtp_port(env)
      user_name = value(env, "SMTP_USERNAME")

      {
        address: address,
        port: port,
        user_name: user_name,
        password: value(env, "SMTP_PASSWORD"),
        authentication: (:plain if user_name),
        tls: port == IMPLICIT_TLS_PORT,
        enable_starttls: port != IMPLICIT_TLS_PORT
      }.compact
    end

    private

    # Always base 10: Integer() alone reads a leading zero as octal, so "0465"
    # would select port 309 and the wrong TLS mode. Anything that isn't a
    # decimal number raises ArgumentError at boot.
    def smtp_port(env)
      port = value(env, "SMTP_PORT")
      port ? Integer(port, 10) : DEFAULT_SMTP_PORT
    end

    # A blank variable counts as unset, so an empty value in a manifest falls
    # back to the default rather than producing an invalid setting.
    def value(env, name)
      setting = env[name].to_s.strip
      setting unless setting.empty?
    end
  end
end
