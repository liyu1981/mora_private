defmodule Mora.Bidding.Planner do
  alias Mora.Auction.Context

  def plan(%{aid: aid, bidding: %{cpm: cpm}} = ad) do
    Map.put(ad, :bid, %{
      id: aid,
      cpm: cpm
    })
  end

  def plan(%{aid: aid, bidding: %{cpc: cpc}} = ad) do
    cpc2cpm_fn = Context.genfn_bid(:cpc, %{id: aid})

    Map.put(ad, :bid, %{
      id: ad.aid,
      cpm: cpc2cpm_fn.(cpc)
    })
  end

  def plan(%{aid: aid, bidding: %{cpa: cpa}} = ad) do
    cpa2cpm_fn = Context.genfn_bid(:cpa, %{id: aid})

    Map.put(ad, :bid, %{
      id: ad.aid,
      cpm: cpa2cpm_fn.(cpa)
    })
  end
end
