defmodule Mora.AuctionEngine.BidCalculatorTest do
  use ExUnit.Case
  doctest Mora.AuctionEngine.BidCalculator

  alias Mora.AuctionEngine.BidCalculator

  @id1 "CgImZdncxoVV_oyt8HjDq"

  test "cpm" do
    bid = %{
      id: @id1,
      bid_value: %{type: :cpm, value: 0.5}
    }

    context = %{}
    adjustments = BidCalculator.genfn_bid_adjustment(1.0)

    assert BidCalculator.calculate_bid(bid, context, adjustments) == %{
             id: @id1,
             ecpm: 0.5
           }
  end

  test "cpc" do
    bid = %{
      id: @id1,
      bid_value: %{type: :cpc, value: 0.5}
    }

    ctr = 0.0005

    context = %{
      cpc_to_cpm: BidCalculator.genfn_cpc_to_cpm(ctr)
    }

    adjustments = BidCalculator.genfn_bid_adjustment(1.0)

    assert BidCalculator.calculate_bid(bid, context, adjustments) == %{
             id: @id1,
             ecpm: 1000
           }
  end

  test "cpa" do
    bid = %{
      id: @id1,
      bid_value: %{type: :cpa, value: 0.5}
    }

    ctr = 0.0005
    cvr = 0.0001

    context = %{
      cpa_to_cpm: BidCalculator.genfn_cpa_to_cpm(ctr, cvr)
    }

    adjustments = BidCalculator.genfn_bid_adjustment(1.0)

    assert BidCalculator.calculate_bid(bid, context, adjustments) == %{
             id: @id1,
             ecpm: 10_000_000
           }
  end
end
