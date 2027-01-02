# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc
]

# A wallet identifier is public data, but the field is where someone might paste
# a private key or seed phrase by mistake, and request logging runs before
# validation. Matched by exact name so it also covers ActiveRecord's SQL bind
# logging and #inspect (only blockchain_connections has such a column).
Rails.application.config.filter_parameters += [ /\Aidentifier\z/ ]

# A transaction search can contain private ledger text, and so can the name it
# is saved under. Like identifier, search_name is its own column name so that an
# exact match covers request parameters, SQL binds and #inspect alike: bind
# logging sees only the bare column name and ignores a model's own filters.
Rails.application.config.filter_parameters += [ /\Aq\z/, /\Acriteria\z/, /\Asearch_name\z/ ]

Rails.application.config.filter_parameters += [ /\Aexact_amount\z/, /\Amin_amount\z/, /\Amax_amount\z/ ]
