module SessionsHelper
  # What the login form starts out with. Blank, except in development once
  # `bin/rails demo:seed` has run: then it is the demo user's login. An email
  # passed in the URL wins, and never gets the demo password next to it.
  def login_form_defaults
    return { email: params[:email] } if params[:email].present? || !Rails.env.development?

    require Rails.root.join("lib/dev/demo_data").to_s
    DemoData.credentials || {}
  end
end
