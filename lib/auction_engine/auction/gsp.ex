defmodule Mora.AuctionEngine.Auction.GSP do
  alias Mora.AuctionEngine.Types, as: T

  @last_bid_price 0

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
    sorted_bids = req
      |> Map.get(:bids)
      |> Enum.sort_by(&Map.get(&1, :ecpm))
      |> Enum.reverse()
    second_bid_prices = (
      sorted_bids
        |> Enum.map(&Map.get(&1, :ecpm))
        |> Enum.drop(1)
      ) ++ [@last_bid_price]
    winners = Enum.zip(sorted_bids, second_bid_prices)
      |> Enum.take(slot_count)
    %{
      id: Nanoid.generate(),
      req_id: req.id,
      winning_bids: winners |> Enum.map(fn {bid, price} ->
        %{
          bid: bid,
          track_id: Nanoid.generate(),
          cost: price,
        }
      end)
    }
  end
end
