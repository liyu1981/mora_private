defmodule Mora.Auction.Algorithm.GSPWeightsTest do
  @moduledoc """
  Position weighting in the second-price auction.

  With every weight at 1.0 these reduce to ordinary second price; the point is that a
  slot's weight now decides both which bid wins it and what that bid pays.
  """

  use ExUnit.Case, async: true

  alias Mora.Auction.Algorithm.GSP

  @big "gsp_weights_bid_big"
  @mid "gsp_weights_bid_mid"
  @small "gsp_weights_bid_small"

  @tolerance 1.0e-9

  defp bid(id, ecpm), do: %{id: id, ecpm: ecpm}

  test "an unweighted auction is plain second price" do
    req = %{
      id: "req",
      bids: [bid(@big, 10.0), bid(@mid, 4.0), bid(@small, 1.0)],
      slots: [%{id: "slot1"}, %{id: "slot2"}]
    }

    [first, second] = GSP.do_auction(req).winning_bids

    assert first.bid.id == @big
    assert_in_delta first.cost, 4.0, @tolerance

    assert second.bid.id == @mid
    assert_in_delta second.cost, 1.0, @tolerance
  end

  test "more slots than bids leaves the extra slots empty" do
    req = %{
      id: "req",
      bids: [bid(@big, 10.0)],
      slots: [%{id: "slot1"}, %{id: "slot2"}, %{id: "slot3"}]
    }

    assert [%{bid: %{id: @big}}] = GSP.do_auction(req).winning_bids
  end

  test "a lower-weight position is charged proportionally less" do
    bids = [bid(@big, 10.0), bid(@mid, 4.0)]

    unweighted = GSP.do_auction(%{id: "req", bids: bids, slots: [%{id: "slot1"}, %{id: "slot2"}]})
    [_uf, plain_second] = unweighted.winning_bids

    weighted =
      GSP.do_auction(%{
        id: "req",
        bids: bids,
        slots: [%{id: "slot1", weight: 1.0}, %{id: "slot2", weight: 0.25}]
      })

    [_wf, discounted_second] = weighted.winning_bids

    # the second slot holds the same winner either way; a weight uniform across the
    # slot's bids cannot change which bid wins it, only what it pays
    assert discounted_second.bid.id == plain_second.bid.id
    assert_in_delta discounted_second.cost, plain_second.cost * 0.25, @tolerance
  end

  test "the winner of a discounted slot pays the discounted second price" do
    req = %{
      id: "req",
      bids: [bid(@big, 10.0), bid(@mid, 4.0)],
      slots: [%{id: "slot1", weight: 0.5}]
    }

    [winner] = GSP.do_auction(req).winning_bids

    assert winner.bid.id == @big
    # second highest eCPM (4.0) discounted by the slot weight (0.5)
    assert_in_delta winner.cost, 2.0, @tolerance
  end

  test "a weight of zero or less is treated as 1.0 rather than making a slot free" do
    req = %{
      id: "req",
      bids: [bid(@big, 10.0), bid(@mid, 4.0)],
      slots: [%{id: "slot1", weight: 0}, %{id: "slot2", weight: 1.0}]
    }

    [first, _second] = GSP.do_auction(req).winning_bids

    assert first.bid.id == @big
    assert_in_delta first.cost, 4.0, @tolerance
  end
end
