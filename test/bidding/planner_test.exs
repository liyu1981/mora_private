defmodule Mora.Bidding.PlannerTest do
  use ExUnit.Case

  alias Mora.Bidding.Planner
  alias Mora.Auction.Context

  use Mora.RedixTestHelper

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"
  @id3 "nyJIJs-CIxNB5YE5jaXKZ"

  test "simple ad with fixed cpm/cpc/cpa" do
    ad = %{aid: @id1, bidding: %{cpm: 0.5}}
    ad = Planner.plan(ad)
    assert ad.bid.id == @id1
    assert ad.bid.cpm == 0.5

    {:ok, _} = Context.set_system_context(%{ctr: 0.01})
    ad = %{aid: @id2, bidding: %{cpc: 0.03}}
    ad = Planner.plan(ad)
    assert ad.bid.id == @id2
    assert ad.bid.cpm == 3.0

    {:ok, _} = Context.set_system_context(%{ctr: 0.01, cvr: 0.05})
    ad = %{aid: @id3, bidding: %{cpa: 0.00065}}
    ad = Planner.plan(ad)
    assert ad.bid.id == @id3
    assert ad.bid.cpm == 1.3
  end
end
