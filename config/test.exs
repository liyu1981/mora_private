import Config

# configure the auction engine server pool
config :mora, Mora.Auction.AuctionServer,
  pool_size: 2,
  max_overflow: 1

# configure the signal cxr server pool
config :mora, Mora.Signal.Cxr.CxrServer,
  pool_size: 2,
  max_overflow: 1

# configure redis
config :mora, Mora.Redix,
  host: "localhost",
  port: 6379,
  database: 2,
  pool_size: 2,
  max_overflow: 1

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :mora, Mora.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  port: 54320,
  database: "mora_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# clickhouse
config :mora, Mora.ChRepo,
  # url must have db name in the end otherwise Ch will report error
  url: "http://localhost:8123/mora_test#{System.get_env("MIX_TEST_PARTITION")}",
  username: "default",
  password: "mora_dev",
  database: "mora_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2,
  log: :debug,
  loggers: [{Ecto.LogEntry, :log, [:debug]}]

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :mora, MoraWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "zAwzYei+OajdyKpMY1W+/61uoWo9OcyEPDPVlF+ojiY4Z4ehPI3errZuMkNjm1Vb",
  server: false

# In test we don't send emails
config :mora, Mora.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true
