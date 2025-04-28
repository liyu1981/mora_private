defmodule Mora.Signal.Cxr.CxrServer do
  use GenServer

  alias Mora.Signal.Cxr

  import Mora.Common.Util

  require Logger

  # public API

  def add_event(
        %{
          "type" => _type,
          "payload" => %{
            "adp_id" => _,
            "source_id" => _,
            "target_id" => _id,
            "timestamp" => _ts,
            "context" => _ctx
          }
        } = event
      ) do
    :poolboy.transaction(:signal_cxr_server_pool, fn pid ->
      GenServer.call(pid, {:add, event})
    end)
  end

  def get_ctr(adp_id, target_id) do
    :poolboy.transaction(:signal_cxr_server_pool, fn pid ->
      GenServer.call(pid, {:get_ctr, adp_id, target_id})
    end)
  end

  def get_cvr(adp_id, target_id) do
    :poolboy.transaction(:signal_cxr_server_pool, fn pid ->
      GenServer.call(pid, {:get_cvr, adp_id, target_id})
    end)
  end

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, handle_name_properly(opts))
  end

  # callback implementation

  @impl true
  def init(_) do
    pool_size = Application.get_env(:mora, __MODULE__)[:pool_size]
    max_overflow = Application.get_env(:mora, __MODULE__)[:max_overflow]

    poolboy_config = [
      {:name, {:local, :signal_cxr_server_pool}},
      {:worker_module, Cxr},
      {:size, pool_size},
      {:max_overflow, max_overflow}
    ]

    children = [
      :poolboy.child_spec(:auction_server_pool, poolboy_config)
    ]

    opts = [strategy: :one_for_one, name: SignalCxrServer.Supervisor]

    Logger.info("Starting SignalCxrServer pool size: #{pool_size}, overflow: #{max_overflow}")
    Supervisor.start_link(children, opts)

    {:ok, %{}}
  end
end
