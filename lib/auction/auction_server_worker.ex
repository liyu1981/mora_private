defmodule Mora.Auction.AuctionServerWorker do
  use GenServer

  alias Mora.Auction
  alias Mora.Auction.Types

  # public API

  def ping(pid) do
    GenServer.call(pid, :ping)
  end

  @spec do_auction(
          GenServer.server(),
          Types.auction_type(),
          Types.auction_request()
        ) :: Types.auction_results() | {:error, String.t()}
  def do_auction(pid, type, req) do
    GenServer.call(pid, {:do_auction, type, req})
  end

  def start_link(initial_state) do
    GenServer.start_link(__MODULE__, initial_state)
  end

  # callbacks implementation

  @impl true
  def init(initial_state) do
    {:ok, initial_state}
  end

  @impl true
  def handle_call(:ping, _from, state) do
    {:reply, :pong, state}
  end

  # Bid normalization and auction execution live in `Mora.Auction`, so this worker
  # and the in-process path used by `MoraApi.Controllers.AdServe` cannot drift apart.
  @impl true
  def handle_call({:do_auction, type, req}, _from, state) do
    case type do
      :gsp -> {:reply, Auction.do_gsp_auction(req), state}
      :vcg -> {:reply, Auction.do_vcg_auction(req), state}
      _ -> {:reply, {:error, "unknown req type: #{type}"}, state}
    end
  end

  @impl true
  def handle_info(_msg, state) do
    {:noreply, state}
  end
end
