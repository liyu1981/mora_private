defmodule Mora.Auction do
  alias Mora.Auction.Context
  alias Mora.Auction.Algorithm.GSP
  alias Mora.Auction.Algorithm.VCG

  def do_auction(%{id: id, ads_biddings: ads_biddings, auction_type: auction_type} = pipeline) do
    results =
      case auction_type do
        "gsp" -> do_gsp_auction(%{id: id, bids: ads_biddings})
        "vcg" -> do_vcg_auction(%{id: id, bids: ads_biddings})
        _ -> raise ArgumentError, "wrong auction type #{auction_type}"
      end

    pipeline |> Map.put(:auction_results, results)
  end

  def do_gsp_auction(req) do
    normalized_req = %{req | bids: normalize_bids(req.bids)}
    GSP.do_auction(normalized_req)
  end

  def do_vcg_auction(req) do
    normalized_req = %{req | bids: normalize_bids(req.bids)}
    VCG.do_auction(normalized_req)
  end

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
