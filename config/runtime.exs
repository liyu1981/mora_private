import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

if config_env() == :prod do
  # Every credential is read from the environment in production. config.exs holds
  # development defaults only; see .env.example for the full list.
  config :mora, Mora.Vault,
    ciphers: [
      default: {
        Cloak.Ciphers.AES.GCM,
        tag: "AES.GCM.V1", key: System.fetch_env!("ENCRYPTION_KEY")
      }
    ]

  # Signs the tracking pixel URLs. Rotating it invalidates in-flight URLs, so treat
  # it as rotate-with-overlap or accept a short window of dropped impressions.
  config :mora, :tracking_secret, System.fetch_env!("TRACKING_SECRET")

  config :mora, Mora.ChRepo,
    url: System.fetch_env!("CLICKHOUSE_URL"),
    username: System.fetch_env!("CLICKHOUSE_USER"),
    password: System.fetch_env!("CLICKHOUSE_PASSWORD"),
    database: System.fetch_env!("CLICKHOUSE_DATABASE")

  config :mora, Mora.Redix,
    host: System.get_env("REDIS_HOST", "localhost"),
    port: String.to_integer(System.get_env("REDIS_PORT", "6379")),
    database: String.to_integer(System.get_env("REDIS_DATABASE", "1")),
    pool_size: String.to_integer(System.get_env("REDIS_POOL_SIZE", "5")),
    max_overflow: String.to_integer(System.get_env("REDIS_MAX_OVERFLOW", "2"))

  config :mora, Mora.OpenSearch,
    url: System.fetch_env!("OPENSEARCH_URL"),
    username: System.get_env("OPENSEARCH_USERNAME"),
    password: System.get_env("OPENSEARCH_PASSWORD")

  # KAFKA_HOSTS is a comma-separated host:port list, because an env var cannot hold
  # a list of tuples. Parsed inline: runtime.exs is a script, so a defp would not be in
  # scope for the config call above it.
  kafka_hosts =
    System.fetch_env!("KAFKA_HOSTS")
    |> String.split(",", trim: true)
    |> Enum.map(fn endpoint ->
      [host, port] = String.split(String.trim(endpoint), ":")
      {host, String.to_integer(port)}
    end)

  config :mora, Mora.Signal.Producer,
    topic: System.get_env("KAFKA_TOPIC", "mora.signal.cxr"),
    kafka_hosts: kafka_hosts,
    partitions: String.to_integer(System.get_env("KAFKA_PARTITIONS", "2"))

  config :mora, Mora.Signal.Consumer,
    concurrency: String.to_integer(System.get_env("KAFKA_CONSUMER_CONCURRENCY", "4"))

  # Budget holds whose impression never arrived come back after this long.
  config :mora, Mora.Budget.Sweeper,
    interval_ms: String.to_integer(System.get_env("BUDGET_SWEEPER_INTERVAL_MS", "60000"))

  # Per-user impression cap, enforced on the serve path.
  config :mora, Mora.Budget.FrequencyCap,
    impression_cap: String.to_integer(System.get_env("FREQUENCY_IMPRESSION_CAP", "3")),
    window_seconds: String.to_integer(System.get_env("FREQUENCY_WINDOW_SECONDS", "86400"))

  # Which role this node runs as: "serving" (the auction), "pixel" (the tracking
  # path), or "all" for a combined node. Two nodes of the same image with different
  # values deploy and scale independently.
  config :mora,
         :release_mode,
         System.get_env("MORA_RELEASE_MODE", "all")

  # The ads-manager UI (/manager) operator password. Unset disables the login form
  # rather than defaulting to a known password; the API's bearer tokens are the
  # production interface, the UI is an operator convenience.
  config :mora, :manager_password, System.get_env("MORA_MANAGER_PASSWORD")

  # Refuse any token that is not a production token. On by default: a development or
  # test token that leaks into a deployment is a credential with no rotation story.
  config :mora,
         :require_production_tokens,
         System.get_env("REQUIRE_PRODUCTION_TOKENS", "true") == "true"

  # How long a retry of an identical ad request replays the original answer.
  config :mora,
         :idempotency_ttl_seconds,
         String.to_integer(System.get_env("IDEMPOTENCY_TTL_SECONDS", "300"))

  config :mora, Mora.RateLimit,
    serve_limit: String.to_integer(System.get_env("SERVE_RATE_LIMIT", "1000")),
    serve_window_seconds: String.to_integer(System.get_env("SERVE_RATE_WINDOW", "1")),
    # a page fires several pixels, so the pixel ceiling is much higher
    pixel_limit: String.to_integer(System.get_env("PIXEL_RATE_LIMIT", "10000")),
    pixel_window_seconds: String.to_integer(System.get_env("PIXEL_RATE_WINDOW", "1")),
    # the manager API is human-paced, so a per-minute window and a much lower cap
    manage_limit: String.to_integer(System.get_env("MANAGE_RATE_LIMIT", "300")),
    manage_window_seconds: String.to_integer(System.get_env("MANAGE_RATE_WINDOW", "60"))
end

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/mora start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :mora, MoraWeb.Endpoint, server: true
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :mora, Mora.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"
  port = String.to_integer(System.get_env("PORT") || "4000")

  config :mora, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :mora, MoraWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      port: port
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :mora, MoraWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :mora, MoraWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Also, you may need to configure the Swoosh API client of your choice if you
  # are not using SMTP. Here is an example of the configuration:
  #
  #     config :mora, Mora.Mailer,
  #       adapter: Swoosh.Adapters.Mailgun,
  #       api_key: System.get_env("MAILGUN_API_KEY"),
  #       domain: System.get_env("MAILGUN_DOMAIN")
  #
  # For this example you need include a HTTP client required by Swoosh API client.
  # Swoosh supports Hackney and Finch out of the box:
  #
  #     config :swoosh, :api_client, Swoosh.ApiClient.Hackney
  #
  # See https://hexdocs.pm/swoosh/Swoosh.html#module-installation for details.
end
