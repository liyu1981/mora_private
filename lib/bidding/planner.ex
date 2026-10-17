defmodule Mora.Bidding.Planner do
  @moduledoc """
  Turns a recalled ad into a bid.

  Two shapes are supported: a fixed bid (a `cpm`, `cpc` or `cpa` straight from the
  ad's bidding spec) and a paced bid (a budget over a time range, which
  `Mora.Bidding.Pacing` scales by how much of the budget has been spent).

  Spend is tracked per ad *and* per slot, so the slot a paced ad is bidding for is
  resolved from the ad's placement, falling back to its first eligible slot. An ad
  with neither still gets a bid rather than raising: one malformed ad must not take
  down a whole serve.
  """

  alias Mora.Bidding.Pacing

  def plan(%{aid: aid, bidding: %{cpm: cpm}} = ad) do
    Map.put(ad, :bid, %{id: aid, cpm: cpm})
  end

  def plan(%{aid: aid, bidding: %{cpc: cpc}} = ad) do
    Map.put(ad, :bid, %{id: aid, cpc: cpc})
  end

  def plan(%{aid: aid, bidding: %{cpa: cpa}} = ad) do
    Map.put(ad, :bid, %{id: aid, cpa: cpa})
  end

  # OCPM bids a target cost per action and is billed per impression. There is no
  # paced ocpm clause: pacing's anchor is an observed impression price, the wrong
  # unit for a per-action target, so `Mora.Campaigns` refuses a paced ocpm ad rather
  # than letting it project a bid the auction cannot price coherently.
  def plan(%{aid: aid, bidding: %{ocpm: ocpm}} = ad) do
    Map.put(ad, :bid, %{id: aid, ocpm: ocpm})
  end

  def plan(%{aid: aid, bidding: %{budget: budget, time_range: tr, cost_bias: :cpm}} = ad) do
    Map.put(ad, :bid, %{id: aid, cpm: Pacing.compute({aid, slot_id(ad), budget, tr, :cpm})})
  end

  def plan(%{aid: aid, bidding: %{budget: budget, time_range: tr, cost_bias: :cpc}} = ad) do
    Map.put(ad, :bid, %{id: aid, cpc: Pacing.compute({aid, slot_id(ad), budget, tr, :cpc})})
  end

  def plan(%{aid: aid, bidding: %{budget: budget, time_range: tr, cost_bias: :cpa}} = ad) do
    Map.put(ad, :bid, %{id: aid, cpa: Pacing.compute({aid, slot_id(ad), budget, tr, :cpa})})
  end

  # The slot a paced ad is spending against: its placement's slot, or the first slot
  # it is eligible for.
  defp slot_id(%{placement: %{slot_id: slot_id}}) when is_binary(slot_id), do: slot_id

  defp slot_id(%{slots: [%{id: slot_id} | _rest]}) when is_binary(slot_id), do: slot_id

  defp slot_id(_ad), do: nil
end
