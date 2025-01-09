defmodule Mora.AuctionEngine.Auction.VCG do
  alias Mora.AuctionEngine.Types, as: T
  alias Mora.AuctionEngine.Auction.GSP, as: GSP

  @spec do_auction(T.auction_request()) :: T.auction_results()
  def do_auction(req) do
    if Map.has_key?(req, :slot_weights) do
      do_vcg_auction(req)
    else
      GSP.do_auction(req)
    end
  end

  defp do_vcg_auction(%{bids: []} = req) do
    %{
      id: Nanoid.generate(),
      req_id: req.id,
      winning_bids: []
    }
  end

  defp do_vcg_auction(%{slot_count: 0} = req) do
    %{
      id: Nanoid.generate(),
      req_id: req.id,
      winning_bids: []
    }
  end

  defp do_vcg_auction(%{slot_count: 1} = req) do
    # when slot_count is 1, vcg reduced to gsp
    GSP.do_auction(req)
  end

  defp do_vcg_auction(req) do
    sorted_bids = req
      |> Map.get(:bids)
      |> Enum.sort_by(&Map.get(&1, :ecpm))
      |> Enum.reverse()
    winners = Enum.take(sorted_bids, req.slot_count)
    total_welfare = calc_total_welfare(winners, req.slot_weights)
    %{
      id: Nanoid.generate(),
      req_id: req.id,
      winning_bids: winners |> Enum.map(fn bid ->
        %{
          bid: bid,
          track_id: Nanoid.generate(),
          cost: calc_vcg_cost(bid, sorted_bids, req, total_welfare),
        }
      end)
    }
  end

  defp calc_vcg_cost(bid, sorted_bids, req, total_welfare) do
    without_winner_sorted_bids = sorted_bids |> Enum.reject(fn b -> b.id == bid.id end)
    alternative_winners = without_winner_sorted_bids |> Enum.take(req.slot_count)
    alternative_total_welfare = calc_total_welfare(alternative_winners, req.slot_weights)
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
