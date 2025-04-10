defmodule Mora.Auction.AuctionServerWorker do
  use GenServer

  alias Mora.Auction.Context
  alias Mora.Auction.Algorithm.GSP
  alias Mora.Auction.Algorithm.VCG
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

  @impl true
  def handle_call({:do_auction, type, req}, _from, state) do
    case type do
      :gsp -> {:reply, do_gsp_auction(req), state}
      :vcg -> {:reply, do_vcg_auction(req), state}
      _ -> {:reply, {:error, "unknown req type: #{type}"}, state}
    end
  end

  @impl true
  def handle_info(_msg, state) do
    {:noreply, state}
  end

  # internal functions

  @spec do_gsp_auction(Types.auction_request()) :: Types.auction_results()
  def do_gsp_auction(req) do
    normalized_req = %{req | bids: normalize_bids(req.bids)}
    GSP.do_auction(normalized_req)
  end

  @spec do_vcg_auction(Types.auction_request()) :: Types.auction_results()
  def do_vcg_auction(req) do
    normalized_req = %{req | bids: normalize_bids(req.bids)}
    VCG.do_auction(normalized_req)
  end

  @spec normalize_bids([Types.bid()]) :: [Types.normalized_bid()]
  def normalize_bids(bids) do
    Enum.map(bids, fn bid ->
      case bid do
        %{id: _, cpm: cpm} ->
          gfn_adj = Context.genfn_bid(:adjustment, bid)
          Map.put(bid, :ecpm, gfn_adj.(cpm))

        %{id: _, cpc: cpc} ->
          gfn_cpc = Context.genfn_bid(:cpc, bid)
          gfn_adj = Context.genfn_bid(:adjustment, bid)
          Map.put(bid, :ecpm, gfn_adj.(gfn_cpc.(cpc)))

        %{id: _, cpa: cpa} ->
          gfn_cpa = Context.genfn_bid(:cpa, bid)
          gfn_adj = Context.genfn_bid(:adjustment, bid)
          Map.put(bid, :ecpm, gfn_adj.(gfn_cpa.(cpa)))

        _ ->
          raise "unknown bid type"
      end
    end)
  end
end
