defmodule Mora.AuctionEngine.AuctionServer do
  use GenServer

  alias Mora.AuctionEngine.Context
  alias Mora.AuctionEngine.Auction

  # Client API

  def start_link(initial_state) do
    GenServer.start_link(__MODULE__, initial_state)
  end

  def ping(pid) do
    GenServer.call(pid, :ping)
  end

  def do_auction(pid, type, req) do
    GenServer.call(pid, {:do_auction, type, req})
  end

  # implementation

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

  def do_gsp_auction(req) do
    normalized_req = %{req | bids: normalize_bids(req.bids)}
    Auction.GSP.do_auction(normalized_req)
  end

  def do_vcg_auction(req) do
    normalized_req = %{req | bids: normalize_bids(req.bids)}
    Auction.VCG.do_auction(normalized_req)
  end

  def normalize_bids(bids) do
    Enum.map(bids, fn bid ->
      case bid do
        %{cpm: cpm} ->
          gfn_adj = Context.genfn_bid(:adjustment, bid)
          Map.put(bid, :ecpm, gfn_adj.(cpm))

        %{cpc: cpc} ->
          gfn_cpc = Context.genfn_bid(:cpc, bid)
          gfn_adj = Context.genfn_bid(:adjustment, bid)
          Map.put(bid, :ecpm, gfn_adj.(gfn_cpc.(cpc)))

        %{cpa: cpa} ->
          gfn_cpa = Context.genfn_bid(:cpa, bid)
          gfn_adj = Context.genfn_bid(:adjustment, bid)
          Map.put(bid, :ecpm, gfn_adj.(gfn_cpa.(cpa)))
      end
    end)
  end
end
