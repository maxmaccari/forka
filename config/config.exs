# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :forka,
  ecto_repos: [Forka.Repo],
  generators: [timestamp_type: :utc_datetime, binary_id: true]

config :forka, Forka.Repo,
  primary_key_type: :binary_id,
  foreign_key_type: :binary_id

# Configures the endpoint
config :forka, ForkaWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: ForkaWeb.ErrorHTML, json: ForkaWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Forka.PubSub,
  live_view: [signing_salt: "iWf71bUl"]

# Configures the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :forka, Forka.Mailer, adapter: Swoosh.Adapters.Local

# The address every email is sent from, as {"Forka", address}. Production sets it from
# MAIL_FROM in config/runtime.exs (MAX-100).
config :forka, :mail_from, "contact@example.com"

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.17.11",
  forka: [
    args:
      ~w(js/app.js --bundle --target=es2017 --outdir=../priv/static/assets --external:/fonts/* --external:/images/*),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.5",
  forka: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/app.css
    ),
    cd: Path.expand("..", __DIR__)
  ]

# Configures Backpex
config :backpex,
  pubsub_server: Forka.PubSub,
  translator_function: {ForkaWeb.CoreComponents, :translate_backpex},
  error_translator_function: {ForkaWeb.CoreComponents, :translate_error}

# Configures Elixir's Logger
config :logger, :console,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Filter sensitive parameters from Phoenix logs (keeps Phoenix's defaults plus "email")
config :phoenix, :filter_parameters, ["password", "token", "email"]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
