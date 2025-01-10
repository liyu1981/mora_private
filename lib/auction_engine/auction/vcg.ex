defmodule Mora.AuctionEngine.Auction.VCG do
  alias Mora.AuctionEngine.Types, as: T
  alias Mora.AuctionEngine.Auction.GSP, as: GSP

  @default_ctr 1.0

  @spec do_auction(T.auction_request()) :: T.auction_results()
  def do_auction(req) do
    do_vcg_auction(req)
  end

  defp do_vcg_auction(%{bids: []} = req) do
    %{
      id: Nanoid.generate(),
      req_id: req.id,
      winning_bids: []
    }
  end

  defp do_vcg_auction(%{slots: []} = req) do
    %{
      id: Nanoid.generate(),
      req_id: req.id,
      winning_bids: []
    }
  end

  defp do_vcg_auction(%{slots: [_ | []]} = req) do
    # when slot_count is 1, vcg reduced to gsp
    GSP.do_auction(req)
  end

  defp do_vcg_auction(req) do
    slot_count = Enum.count(req.slots)
    slot_weights = req
      |> Map.get(:slots)
      |> Enum.map(&Map.get(&1, :ctr, @default_ctr))
    sorted_bids = req
      |> Map.get(:bids)
      |> Enum.sort_by(&Map.get(&1, :ecpm))
      |> Enum.reverse()
    winners = Enum.take(sorted_bids, slot_count)
    total_welfare = calc_total_welfare(winners, slot_weights)
    %{
      id: Nanoid.generate(),
      req_id: req.id,
      winning_bids: winners |> Enum.map(fn bid ->
        %{
          bid: bid,
          track_id: Nanoid.generate(),
          cost: calc_vcg_cost(bid, sorted_bids, slot_count, slot_weights, total_welfare),
        }
      end)
    }
  end

  defp calc_vcg_cost(bid, sorted_bids, slot_count, slot_weights, total_welfare) do
    without_winner_sorted_bids = sorted_bids |> Enum.reject(fn b -> b.id == bid.id end)
    alternative_winners = without_winner_sorted_bids |> Enum.take(slot_count)
    alternative_total_welfare = calc_total_welfare(alternative_winners, slot_weights)
    # IO.inspect([total_welfare, alternative_total_welfare])
    total_welfare - alternative_total_welfare
  end

  def calc_total_welfare([], _slot_weights) do
    0
  end

  def calc_total_welfare([ %{ecpm: ecpm} | rest_bids ], [ w | rest_weights ]) do
    ecpm * w + calc_total_welfare(rest_bids, rest_weights)
  end

end
