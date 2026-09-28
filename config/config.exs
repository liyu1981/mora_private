# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :mora,
  ecto_repos: [Mora.Repo, Mora.ChRepo],
  generators: [timestamp_type: :utc_datetime]

# Configures the endpoint
config :mora, MoraWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: MoraWeb.ErrorHTML, json: MoraWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Mora.PubSub,
  live_view: [signing_salt: "2J5dsewO"]

# Configures the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :mora, Mora.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.17.11",
  mora: [
    args:
      ~w(js/app.js --bundle --target=es2017 --outdir=../priv/static/assets --external:/fonts/* --external:/images/*),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "3.4.3",
  mora: [
    args: ~w(
      --config=tailwind.config.js
      --input=css/app.css
      --output=../priv/static/assets/app.css
    ),
    cd: Path.expand("../assets", __DIR__)
  ]

# Configures Elixir's Logger
config :logger, :console,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

config :nanoid,
  size: 21,
  alphabet: "_-0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"

# Configure your database
config :mora, Mora.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "mora",
  port: 54320,
  stacktrace: true,
  show_sensitive_data_on_connection_error: true,
  pool_size: 10

# configure redis
config :mora, Mora.Redix,
  host: "localhost",
  port: 6379,
  database: 1,
  pool_size: 5,
  max_overflow: 2

# Kafka
config :mora, Mora.Pulse, kafka_hosts: [{"localhost", 9092}]

# clickhouse
config :mora, Mora.ChRepo,
  # url must have db name in the end otherwise Ch will report error
  url: "http://localhost:8123/mora",
  username: "default",
  password: "mora",
  database: "mora"

# configure the open search
config :mora, Mora.OpenSearch,
  url: "http://localhost:9200",
  username: "admin",
  password: "admin"

# Secret used to sign tracking URLs (HMAC-SHA256). Dev/test only — production reads
# TRACKING_SECRET from the environment, see runtime.exs.
config :mora, :tracking_secret, "dev_tracking_secret_do_not_use_in_production"

# Kafka. The tracking topic carries events from the pixel request path to the
# consumer that writes the analytics copy and commits the budget ledger.
config :mora, Mora.Signal.Producer,
  topic: "mora.signal.cxr",
  kafka_hosts: [{"localhost", 9092}],
  partitions: 2

config :mora, Mora.Signal.Consumer,
  concurrency: 2

# Budget holds whose impression never arrived are returned after this long.
config :mora, Mora.Budget.Sweeper, interval_ms: 60_000

# Per-user impression cap, enforced on the serve path.
config :mora, Mora.Budget.FrequencyCap,
  impression_cap: 3,
  window_seconds: 86_400

# configure Cloak, only for dev/test, see runtime.exs for overrides
config :mora, Mora.Vault,
  ciphers: [
    default: {
      Cloak.Ciphers.AES.GCM,
      tag: "AES.GCM.V1", key: "encryption_key must be 32 bytes!"
    }
  ]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
