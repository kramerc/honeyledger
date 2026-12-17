class ApplicationMailer < ActionMailer::Base
  # Production sets config.x.mailer_from from MAILER_FROM (config/mail_delivery.rb);
  # development and test keep the placeholder whatever the shell or .env says.
  default from: -> { Rails.configuration.x.mailer_from.presence || "from@example.com" }
  layout "mailer"
end
