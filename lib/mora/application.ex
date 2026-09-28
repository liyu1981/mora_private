defmodule Mora.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      # needed by general encrypt/decrypt functions, like Token
      Mora.Vault,
      {Registry, keys: :unique, name: Mora.Registry},

      # Now Mora related
      Mora.Redix,
      Mora.Repo,
      Mora.ChRepo,
      # the tracking pixel only publishes here; it never writes to ClickHouse
      Mora.Signal.Producer,
      Mora.OpenSearch,
      # drains the tracking topic: writes the analytics copy and commits the budget
      # ledger. In a split deployment this belongs to the pixel service, not here.
      Mora.Signal.Supervisor,

      # Phoenix related
      {DNSCluster, query: Application.get_env(:mora, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Mora.PubSub},

      # Start the Finch HTTP client for sending emails
      {Finch, name: Mora.Finch},
      MoraWeb.Telemetry,
      # Start a worker by calling: Mora.Worker.start_link(arg)
      # {Mora.Worker, arg},
      # Returns budget held by reservations whose impression never arrived
      Mora.Budget.Sweeper,
      # Feeds observed CTR/CVR back into bidding
      Mora.Signal.Feedback,
      # Start to serve requests, typically the last entry
      MoraWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Mora.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    MoraWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
