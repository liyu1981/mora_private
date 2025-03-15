defmodule Mora.AuctionEngine.BidCalculatorTest do
  use ExUnit.Case
  doctest Mora.AuctionEngine.BidCalculator

  alias Mora.AuctionEngine.BidCalculator

  test "cpm" do
    adjustments = BidCalculator.genfn_bid_adjustment(1.0)
    assert adjustments.(0.5) == 0.5
  end

  test "cpc" do
    ctr = 0.0005
    cpc_to_cpm = BidCalculator.genfn_cpc_to_cpm(ctr)
    assert cpc_to_cpm.(0.5) == 1000
  end

  test "cpa" do
    ctr = 0.0005
    cvr = 0.0001
    cpa_to_cpm = BidCalculator.genfn_cpa_to_cpm(ctr, cvr)
    assert cpa_to_cpm.(0.5) == 10_000_000
  end
end
