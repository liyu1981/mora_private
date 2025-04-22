defmodule Mora.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      Mora.Redix,
      Mora.Repo,
      Mora.ChRepo,
      {DNSCluster, query: Application.get_env(:mora, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Mora.PubSub},

      # Start the AuctionEngine server
      {Mora.Auction.AuctionServer, [name: Mora.Auction.AuctionServer]},
      {Mora.Signal.Cxr.CxrServer, [name: Mora.Signal.Cxr.CxrServer]},

      # Start the Finch HTTP client for sending emails
      {Finch, name: Mora.Finch},
      {Mora.OpenSearch, []},
      MoraWeb.Telemetry,
      # Start a worker by calling: Mora.Worker.start_link(arg)
      # {Mora.Worker, arg},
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
