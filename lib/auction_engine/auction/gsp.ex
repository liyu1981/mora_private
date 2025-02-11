defmodule Mora.AuctionEngine.Auction.GSP do
  alias Mora.AuctionEngine.Types, as: T

  @last_bid_cost 0

  @spec do_auction(T.auction_request()) :: T.auction_results()
  def do_auction(req) do
    do_second_price_auction(req)
  end

  defp do_second_price_auction(%{bids: []} = req) do
    %{
      id: Nanoid.generate(),
      req_id: req.id,
      winning_bids: []
    }
  end

  defp do_second_price_auction(%{slots: []} = req) do
    %{
      id: Nanoid.generate(),
      req_id: req.id,
      winning_bids: []
    }
  end

  defp do_second_price_auction(req) do
    slot_count = Enum.count(req.slots)
    len_slots = length(req.slots)
    len_bids = length(req.bids)
    slot_ctrs = if len_slots <= len_bids do
      Enum.map(req.slots, &Map.get(&1, :ctr, 1.0)) ++ List.duplicate(0, len_bids - len_slots)
    else
      req.slots |> Enum.take(len_bids) |> Enum.map(&Map.get(&1, :ctr, 1.0))
    end
    sorted_bids = Enum.zip(slot_ctrs, Map.get(req, :bids))
      |> Enum.map(fn {ctr, %{ecpm: ecpm}} -> ctr * ecpm end)
      |> Enum.with_index()
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.reverse()
    bids_map = Map.get(req, :bids)
      |> Enum.with_index()
      |> Enum.reduce(%{}, fn {bid, index}, acc -> Map.put(acc, index, bid) end)
    second_bid_costs = (
      sorted_bids
        |> Enum.map(fn {_, index} -> Map.get(bids_map, index) end)
        |> Enum.map(&Map.get(&1, :ecpm))
        |> Enum.drop(1)
      ) ++ [@last_bid_cost]
    winners = Enum.zip(sorted_bids, second_bid_costs)
      |> Enum.take(slot_count)
    %{
      id: Nanoid.generate(),
      req_id: req.id,
      winning_bids: winners |> Enum.map(fn {{_, index}, cost} ->
        %{
          bid: Map.get(bids_map, index),
          track_id: Nanoid.generate(),
          cost: cost,
        }
      end)
    }
  end
end
