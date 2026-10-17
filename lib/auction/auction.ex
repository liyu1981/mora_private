defmodule Mora.Auction do
  alias Mora.Auction.Algorithm.GSP
  alias Mora.Auction.Algorithm.VCG
  alias Mora.Auction.Context
  alias Mora.Auction.Contract
  alias Mora.Auction.SlotWeightGenerator

  @doc """
  Runs the auction over the bids in `pipeline` and returns the pipeline with
  `:auction_results` populated.

  `slots` must reach the auction: GSP caps the number of winners at the slot count and
  VCG prices each winner against the slot CTRs, so dropping it raises `KeyError`
  whenever at least one ad is recalled.
  """
  def do_auction(%{id: id, ads_biddings: ads_biddings, auction_type: auction_type} = pipeline) do
    results =
      case auction_type do
        "gsp" -> do_gsp_auction(build_request(id, ads_biddings, pipeline))
        "vcg" -> do_vcg_auction(build_request(id, ads_biddings, pipeline))
        _ -> raise ArgumentError, "wrong auction type #{auction_type}"
      end

    pipeline |> Map.put(:auction_results, results)
  end

  @doc "Builds the auction request, normalizing the pipeline's slot ids."
  def build_request(id, ads_biddings, pipeline) do
    %{
      id: id,
      bids: Enum.map(ads_biddings, &to_bid/1),
      slots:
        pipeline
        |> Map.get(:slots)
        |> Contract.normalize_slots()
        |> SlotWeightGenerator.weight_slots(Map.get(pipeline, :slot_weighting))
    }
  end

  # `Mora.Bidding.place_bids/1` returns the ad with its bid nested under `:bid`, but
  # the auction algorithms expect flat bids. The originating ad rides along on the bid
  # as `:ad` so the renderer can use the winning ad's creative and landing spec. The
  # nested bid is dropped so the ad does not carry a copy of the bid that carries it.
  defp to_bid(%{bid: bid} = ad) when is_map(bid) do
    Map.put(bid, :ad, Map.delete(ad, :bid))
  end

  defp to_bid(bid) when is_map(bid), do: bid

  def do_gsp_auction(req) do
    GSP.do_auction(normalize_request(req))
  end

  def do_vcg_auction(req) do
    VCG.do_auction(normalize_request(req))
  end

  defp normalize_request(req) do
    %{
      req
      | bids: normalize_bids(req.bids),
        slots: Contract.normalize_slots(Map.get(req, :slots))
    }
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

        %{id: _, ocpm: ocpm} ->
          gfn_ocpm = Context.genfn_bid(:ocpm, bid)
          gfn_adj = Context.genfn_bid(:adjustment, bid)
          Map.put(bid, :ecpm, gfn_adj.(gfn_ocpm.(ocpm)))

        _ ->
          raise "unknown bid type"
      end
    end)
  end
end
