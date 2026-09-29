defmodule Mora.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  alias Mora.ReleaseMode

  @impl true
  def start(_type, _args) do
    :ok = ReleaseMode.validate!()

    children =
      common() ++ serving_children() ++ pixel_children() ++ web_children()

    opts = [strategy: :one_for_one, name: Mora.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Needed by both roles: the budget ledger is authoritative for money, so the pixel
  # role writes it too, and the vault encrypts tokens on both paths.
  defp common do
    [
      Mora.Vault,
      {Registry, keys: :unique, name: Mora.Registry},
      Mora.Redix,
      Mora.Repo
    ]
  end

  # The auction. Deliberately free of Kafka and ClickHouse: an event pipeline outage
  # must not stop ad serving.
  defp serving_children do
    if ReleaseMode.serving?() do
      [Mora.OpenSearch]
    else
      []
    end
  end

  # The tracking path: publish on the request, consume into the ledger and the
  # analytics copy, return stale holds, and feed observed rates back into bidding.
  defp pixel_children do
    if ReleaseMode.pixel?() do
      [
        Mora.ChRepo,
        Mora.Signal.Producer,
        Mora.Signal.Supervisor,
        Mora.Budget.Sweeper,
        Mora.Signal.Feedback
      ]
    else
      []
    end
  end

  defp web_children do
    [
      {DNSCluster, query: Application.get_env(:mora, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Mora.PubSub},
      {Finch, name: Mora.Finch},
      MoraWeb.Telemetry,
      MoraWeb.Endpoint
    ]
  end
end
