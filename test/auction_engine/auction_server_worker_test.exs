defmodule Mora.AuctionEngine.AuctionServerWorkerTest do
  use ExUnit.Case

  alias Mora.AuctionEngine.AuctionServerWorker
  alias Mora.AuctionEngine.Context

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"
  @id3 "nyJIJs-CIxNB5YE5jaXKZ"
  @id4 "bo5nqykmXdYz3QGCHur3f"
  @slot_id1 "slot1"
  @slot_id2 "slot2"
  @slot_id3 "slot3"

  @tolerance 1.0e-9

  setup do
    Context.set_system_context(%{ctr: 0.1, cvr: 0.01, adjustment: 1.0})
    {:ok, pid} = AuctionServerWorker.start_link([])
    {:ok, auction_server: pid}
  end

  test "ping", %{auction_server: as} do
    assert AuctionServerWorker.ping(as) == :pong
  end

  test "auction", %{auction_server: as} do
    req = %{
      id: @id1,
      bids: [%{id: @id2, cpm: 0.7}, %{id: @id3, cpc: 0.03}, %{id: @id4, cpa: 0.00065}],
      slots: [%{id: @slot_id1}, %{id: @slot_id2}, %{id: @slot_id3}]
    }

    results = AuctionServerWorker.do_auction(as, :gsp, req)
    assert results.req_id == @id1
    assert Enum.count(results.winning_bids) == 3

    w = Enum.at(results.winning_bids, 0)
    assert w.bid.id == @id2
    assert_in_delta(w.cost, 0.65, @tolerance)

    w = Enum.at(results.winning_bids, 1)
    assert w.bid.id == @id4
    assert_in_delta(w.cost, 0.3, @tolerance)

    w = Enum.at(results.winning_bids, 2)
    assert w.bid.id == @id3
    assert_in_delta(w.cost, 0, @tolerance)

    req = %{
      id: @id1,
      bids: [%{id: @id2, cpm: 1.0}, %{id: @id3, cpc: 0.04}, %{id: @id4, cpa: 0.0008}],
      slots: [%{id: @slot_id1, ctr: 1.0}, %{id: @slot_id2, ctr: 0.5}]
    }

    results = AuctionServerWorker.do_auction(as, :vcg, req)
    assert results.req_id == @id1
    assert Enum.count(results.winning_bids) == 2

    w = Enum.at(results.winning_bids, 0)
    assert w.bid.id == @id2
    assert_in_delta(w.cost, 0.6, @tolerance)

    w = Enum.at(results.winning_bids, 1)
    assert w.bid.id == @id4
    assert_in_delta(w.cost, 0.25, @tolerance)
  end
end
