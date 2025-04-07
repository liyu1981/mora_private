defmodule Mora.Auction.Algorithm.GSP do
  alias Mora.Auction.Types, as: T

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
    sorted_bids = req.bids |> Enum.sort_by(&Map.get(&1, :ecpm)) |> Enum.reverse()

    second_bid_costs =
      (sorted_bids
       |> Enum.map(&Map.get(&1, :ecpm))
       |> Enum.drop(1)) ++ [@last_bid_cost]

    winners = Enum.zip(sorted_bids, second_bid_costs) |> Enum.take(length(req.slots))

    %{
      id: Nanoid.generate(),
      req_id: req.id,
      winning_bids:
        winners
        |> Enum.map(fn {bid, cost} ->
          %{
            bid: bid,
            track_id: Nanoid.generate(),
            cost: cost
          }
        end)
    }
  end
end
