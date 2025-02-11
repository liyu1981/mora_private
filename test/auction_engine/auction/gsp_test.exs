defmodule Mora.AuctionEngine.Auction.GSPTest do
  use ExUnit.Case
  doctest Mora.AuctionEngine.Auction.GSP

  alias Mora.AuctionEngine.Auction.GSP

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"
  @id3 "nyJIJs-CIxNB5YE5jaXKZ"
  @id4 "bo5nqykmXdYz3QGCHur3f"
  # @id5 "40n6N4abr4iaN7Mqrx9wb"
  # @id6 "swbBAypvpawAzlC3iZKqB"
  # @id7 "iqDH56mLap92D6FN-eNb4"
  # @id8 "nltuBmr7V-YwkylIhS8hw"
  # @id9 "__o4Kfpd18kyPf56FWCzl"
  @slot_id1 "slot1"
  @slot_id2 "slot2"
  @slot_id3 "slot3"

  test "empty auction" do
    req = %{
      id: @id1,
      bids: [],
      slots: [%{ id: @slot_id1 }],
    }
    assert Map.drop(GSP.do_auction(req), [:id]) == %{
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
    assert Map.drop(GSP.do_auction(req), [:id]) == %{
      req_id: @id1,
      winning_bids: []
    }
  end

  test "normal auction without ctr" do
    req = %{
      id: @id1,
      bids: [%{id: @id2, ecpm: 0.7}, %{id: @id3, ecpm: 0.3}, %{id: @id4, ecpm: 0.65}],
      slots: [%{ id: @slot_id1 }],
    }
    results = GSP.do_auction(req)
    assert results.req_id == @id1
    assert Enum.count(results.winning_bids) == 1
    assert Map.drop(Enum.at(results.winning_bids, 0), [:track_id]) == %{
      bid: %{id: @id2, ecpm: 0.7},
      cost: 0.65
    }
    assert Enum.at(results.winning_bids, 0).track_id |> String.length == 21
  end

  test "full auction without ctr" do
    req = %{
      id: @id1,
      bids: [%{id: @id2, ecpm: 0.7}, %{id: @id3, ecpm: 0.3}, %{id: @id4, ecpm: 0.65}],
      slots: [%{ id: @slot_id1 }, %{ id: @slot_id2 }, %{ id: @slot_id3 }],
    }
    results = GSP.do_auction(req)
    assert results.req_id == @id1
    assert Enum.count(results.winning_bids) == 3
    assert Map.drop(Enum.at(results.winning_bids, 0), [:track_id]) == %{
      bid: %{id: @id2, ecpm: 0.7},
      cost: 0.65
    }
    assert Enum.at(results.winning_bids, 0).track_id |> String.length == 21
    assert Map.drop(Enum.at(results.winning_bids, 1), [:track_id]) == %{
      bid: %{id: @id4, ecpm: 0.65},
      cost: 0.3
    }
    assert Enum.at(results.winning_bids, 1).track_id |> String.length == 21
    assert Map.drop(Enum.at(results.winning_bids, 2), [:track_id]) == %{
      bid: %{id: @id3, ecpm: 0.3},
      cost: 0
    }
    assert Enum.at(results.winning_bids, 2).track_id |> String.length == 21
  end

  test "overflow auction without ctr" do
    req = %{
      id: @id1,
      bids: [%{id: @id2, ecpm: 0.7}],
      slots: [%{ id: @slot_id1 }, %{ id: @slot_id2 }],
    }
    results = GSP.do_auction(req)
    assert results.req_id == @id1
    assert Enum.count(results.winning_bids) == 1
    assert Map.drop(Enum.at(results.winning_bids, 0), [:track_id]) == %{
      bid: %{id: @id2, ecpm: 0.7},
      cost: 0
    }
    assert Enum.at(results.winning_bids, 0).track_id |> String.length == 21
  end

  test "normal auction with ctr" do
    req = %{
      id: @id1,
      bids: [%{id: @id2, ecpm: 0.7}, %{id: @id3, ecpm: 0.3}, %{id: @id4, ecpm: 0.65}],
      slots: [%{ id: @slot_id1, ctr: 0.5 }],
    }
    results = GSP.do_auction(req)
    assert results.req_id == @id1
    assert Enum.count(results.winning_bids) == 1
    assert Map.drop(Enum.at(results.winning_bids, 0), [:track_id]) == %{
      bid: %{id: @id2, ecpm: 0.7},
      cost: 0.65
    }
    assert Enum.at(results.winning_bids, 0).track_id |> String.length == 21
  end

  test "full auction with ctr" do
    req = %{
      id: @id1,
      bids: [%{id: @id2, ecpm: 0.7}, %{id: @id3, ecpm: 0.65}, %{id: @id4, ecpm: 0.3}],
      slots: [%{ id: @slot_id1, ctr: 0.75 }, %{ id: @slot_id2, ctr: 0.5 }, %{ id: @slot_id3, ctr: 0.25 }],
    }
    results = GSP.do_auction(req)
    assert results.req_id == @id1
    assert Enum.count(results.winning_bids) == 3
    assert Map.drop(Enum.at(results.winning_bids, 0), [:track_id]) == %{
      bid: %{id: @id2, ecpm: 0.7},
      cost: 0.65
    }
    assert Enum.at(results.winning_bids, 0).track_id |> String.length == 21
    assert Map.drop(Enum.at(results.winning_bids, 1), [:track_id]) == %{
      bid: %{id: @id3, ecpm: 0.65},
      cost: 0.3
    }
    assert Enum.at(results.winning_bids, 1).track_id |> String.length == 21
    assert Map.drop(Enum.at(results.winning_bids, 2), [:track_id]) == %{
      bid: %{id: @id4, ecpm: 0.3},
      cost: 0
    }
    assert Enum.at(results.winning_bids, 2).track_id |> String.length == 21
  end

  test "overflow auction with ctr" do
    req = %{
      id: @id1,
      bids: [%{id: @id2, ecpm: 0.7}, %{id: @id3, ecpm: 0.3}],
      slots: [%{ id: @slot_id1 }, %{ id: @slot_id2 }, %{ id: @slot_id3 }],
    }
    results = GSP.do_auction(req)
    assert results.req_id == @id1
    assert Enum.count(results.winning_bids) == 2
    assert Map.drop(Enum.at(results.winning_bids, 0), [:track_id]) == %{
      bid: %{id: @id2, ecpm: 0.7},
      cost: 0.3
    }
    assert Enum.at(results.winning_bids, 0).track_id |> String.length == 21
    assert Map.drop(Enum.at(results.winning_bids, 1), [:track_id]) == %{
      bid: %{id: @id3, ecpm: 0.3},
      cost: 0
    }
    assert Enum.at(results.winning_bids, 1).track_id |> String.length == 21
  end

end
