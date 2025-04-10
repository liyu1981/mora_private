defmodule Mora.Auction.AuctionServer do
  use GenServer
  alias Mora.Auction.AuctionServerWorker
  alias Mora.Auction.Types

  require Logger

  # public API

  def ping do
    :poolboy.transaction(:auction_server_pool, fn pid ->
      GenServer.call(pid, :ping)
    end)
  end

  @spec do_auction(
          Types.auction_type(),
          Types.auction_request()
        ) :: Types.auction_results() | {:error, String.t()}
  def do_auction(type, req) do
    :poolboy.transaction(:auction_server_pool, fn pid ->
      GenServer.call(pid, {:do_auction, type, req})
    end)
  end

  def start_link(_) do
    GenServer.start_link(__MODULE__, :ok, name: __MODULE__)
  end

  # callback implementation

  @impl true
  def init(:ok) do
    pool_size = Application.get_env(:mora, __MODULE__)[:pool_size]
    max_overflow = Application.get_env(:mora, __MODULE__)[:max_overflow]

    poolboy_config = [
      {:name, {:local, :auction_server_pool}},
      {:worker_module, AuctionServerWorker},
      {:size, pool_size},
      {:max_overflow, max_overflow}
    ]

    children = [
      :poolboy.child_spec(:auction_server_pool, poolboy_config)
    ]

    opts = [strategy: :one_for_one, name: AuctionServer.Supervisor]

    Logger.info("Starting AuctionServer pool size: #{pool_size}, overflow: #{max_overflow}")
    Supervisor.start_link(children, opts)

    {:ok, %{}}
  end
end
