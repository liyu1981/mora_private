defmodule Mora.AuctionEngine.Auction.VCGTest do
  use ExUnit.Case
  doctest Mora.AuctionEngine.Auction.VCG

  alias Mora.AuctionEngine.Auction.VCG

  @tolerance 1.0e-9

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"
  @id3 "nyJIJs-CIxNB5YE5jaXKZ"
  @id4 "bo5nqykmXdYz3QGCHur3f"
  @slot_id1 "slot1"
  @slot_id2 "slot2"
  @slot_id3 "slot3"
  @slot_id4 "slot4"

  test "empty auction" do
    req = %{
      id: @id1,
      bids: [],
      slots: [%{ id: @slot_id1 }],
    }
    assert Map.drop(VCG.do_auction(req), [:id]) == %{
      req_id: @id1,
      winning_bids: []
    }
  end

  test "no slot auction" do
    req = %{
      id: @id1,
      bids: [%{id: @id2, ecpm: 0.5}],
      slots: [],
    }
    assert Map.drop(VCG.do_auction(req), [:id]) == %{
      req_id: @id1,
      winning_bids: []
    }
  end

  test "no slot ctrs" do
    req = %{
      id: @id1,
      bids: [%{id: @id2, ecpm: 0.7}, %{id: @id3, ecpm: 0.3}, %{id: @id4, ecpm: 0.65}],
      slots: [%{ id: @slot_id1 }, %{ id: @slot_id2 }],
    }
    results = VCG.do_auction(req)
    assert results.req_id == @id1
    assert Enum.count(results.winning_bids) == 2

    w = Enum.at(results.winning_bids, 0)
    assert w.bid == %{id: @id2, ecpm: 0.7}
    assert_in_delta(w.cost, 0.4, @tolerance)
    assert w.track_id |> String.length == 21

    w = Enum.at(results.winning_bids, 1)
    assert w.bid == %{id: @id4, ecpm: 0.65}
    assert_in_delta(w.cost, 0.35, @tolerance)
    assert w.track_id |> String.length == 21
end

  test "slot_count=1 reduced to GSP" do
    req = %{
      id: @id1,
      bids: [%{id: @id2, ecpm: 0.7}, %{id: @id3, ecpm: 0.3}, %{id: @id4, ecpm: 0.65}],
      slots: [%{ id: @slot_id1 }],
    }
    results = VCG.do_auction(req)
    assert results.req_id == @id1
    assert Enum.count(results.winning_bids) == 1
    assert Map.drop(Enum.at(results.winning_bids, 0), [:track_id]) == %{
      bid: %{id: @id2, ecpm: 0.7},
      cost: 0.65
    }
    assert Enum.at(results.winning_bids, 0).track_id |> String.length == 21
  end

  test "normal auction" do
    req = %{
      id: @id1,
      bids: [%{id: @id2, ecpm: 1.0}, %{id: @id3, ecpm: 0.4}, %{id: @id4, ecpm: 0.8}],
      slots: [%{ id: @slot_id1, ctr: 1.0 }, %{ id: @slot_id2, ctr: 0.5 }],
    }
    results = VCG.do_auction(req)
    assert results.req_id == @id1
    assert Enum.count(results.winning_bids) == 2

    w = Enum.at(results.winning_bids, 0)
    assert w.bid == %{id: @id2, ecpm: 1.0}
    assert_in_delta(w.cost, 0.4, @tolerance)
    assert w.track_id |> String.length == 21

    w = Enum.at(results.winning_bids, 1)
    assert w.bid == %{id: @id4, ecpm: 0.8}
    assert_in_delta(w.cost, 0.2, @tolerance)
    assert w.track_id |> String.length == 21
  end

  test "full auction" do
    req = %{
      id: @id1,
      bids: [%{id: @id2, ecpm: 1.0}, %{id: @id3, ecpm: 0.4}, %{id: @id4, ecpm: 0.8}],
      slots: [%{ id: @slot_id1, ctr: 1.0 }, %{ id: @slot_id2, ctr: 0.5 }, %{ id: @slot_id3, ctr: 0.2 }],
    }
    results = VCG.do_auction(req)
    assert results.req_id == @id1
    assert Enum.count(results.winning_bids) == 3

    w = Enum.at(results.winning_bids, 0)
    assert_in_delta(w.cost, 0.48, @tolerance)

    w = Enum.at(results.winning_bids, 1)
    assert_in_delta(w.cost, 0.28, @tolerance)

    w = Enum.at(results.winning_bids, 2)
    assert_in_delta(w.cost, 0.08, @tolerance)
  end

  test "calc_total_welfare" do
    assert VCG.calc_total_welfare([], [1.0, 0.5]) == 0
    assert VCG.calc_total_welfare([%{ecpm: 1.0}, %{ecpm: 0.5}], [1.0, 0.5]) == 1.25
    assert VCG.calc_total_welfare([%{ecpm: 1.0}, %{ecpm: 0.5}], [1.0, 0.5, 0.3]) == 1.25
  end
end
