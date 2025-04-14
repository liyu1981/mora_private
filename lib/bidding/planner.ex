defmodule Mora.Bidding.Planner do
  alias Mora.Bidding.Pacing

  def plan(%{aid: aid, bidding: %{cpm: cpm}} = ad) do
    Map.put(ad, :bid, %{
      id: aid,
      cpm: cpm
    })
  end

  def plan(%{aid: aid, bidding: %{cpc: cpc}} = ad) do
    Map.put(ad, :bid, %{
      id: aid,
      cpc: cpc
    })
  end

  def plan(%{aid: aid, bidding: %{cpa: cpa}} = ad) do
    Map.put(ad, :bid, %{
      id: aid,
      cpa: cpa
    })
  end

  def plan(
        %{
          aid: aid,
          placement: %{slot_id: sid},
          bidding: %{budget: budget, time_range: %{from: _, to: _} = tr, cost_bias: :cpm}
        } = ad
      ) do
    Map.put(ad, :bid, %{
      id: aid,
      cpm: Pacing.compute(:cpm, {aid, sid, budget, tr, :cpm})
    })
  end

  def plan(
        %{
          aid: aid,
          placement: %{slot_id: sid},
          bidding: %{budget: budget, time_range: %{from: _, to: _} = tr, cost_bias: :cpc}
        } = ad
      ) do
    Map.put(ad, :bid, %{
      id: aid,
      cpc: Pacing.compute(:cpc, {aid, sid, budget, tr, :cpc})
    })
  end

  def plan(
        %{
          aid: aid,
          placement: %{slot_id: sid},
          bidding: %{budget: budget, time_range: %{from: _, to: _} = tr, cost_bias: :cpa}
        } = ad
      ) do
    Map.put(ad, :bid, %{
      id: aid,
      cpa: Pacing.compute(:cpa, {aid, sid, budget, tr, :cpa})
    })
  end
end
