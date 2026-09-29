defmodule Mora.Auction.Algorithm.VCG do
  alias Mora.Auction.Algorithm.GSP, as: GSP
  alias Mora.Auction.SlotWeightGenerator, as: Weights
  alias Mora.Auction.Types, as: T

  @placeholder_id "0"
  @default_ctr 1.0
  @decimal_precision 3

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
    formalized_req = formalize_req(req)
    len_slots = length(formalized_req.slots)
    len_bids = length(formalized_req.bids)

    slot_ctrs =
      formalized_req.slots
      |> Enum.take(len_bids)
      # a position weight is applied the same way as a CTR: it scales how much a bid
      # is worth in that position. With every weight at 1.0 this is unchanged.
      |> Enum.map(fn slot ->
        Map.get(slot, :ctr, @default_ctr) * Weights.weight(slot)
      end)

    sorted_bids = formalized_req.bids |> Enum.sort_by(&Map.get(&1, :ecpm)) |> Enum.reverse()
    winners = Enum.take(sorted_bids, len_slots)
    final_winners = winners |> Enum.take(length(req.slots))

    %{
      id: Nanoid.generate(),
      req_id: req.id,
      winning_bids:
        final_winners
        |> Enum.with_index()
        |> Enum.map(fn {bid, index} ->
          cost = calc_vcg_cost(index, bid, sorted_bids, slot_ctrs)

          %{
            bid: bid,
            track_id: Nanoid.generate(),
            cost: cost
          }
        end)
        |> Enum.reject(fn %{bid: %{id: id}} -> id == @placeholder_id end)
    }
  end

  def formalize_req(%{slots: slots, bids: bids} = req) when length(slots) >= length(bids) do
    req
    |> Map.put(
      :bids,
      bids ++ List.duplicate(%{id: @placeholder_id, ecpm: 0}, length(slots) - length(bids))
    )
  end

  def formalize_req(%{slots: slots, bids: bids} = req) when length(slots) < length(bids) do
    req
  end

  defp remove_at_index(list, index) do
    {left, right} = Enum.split(list, index)
    left ++ tl(right)
  end

  def calc_vcg_cost(index, bid, sorted_bids, slot_ctrs) do
    value1 =
      (Enum.zip(slot_ctrs, sorted_bids)
       |> Enum.map(fn {ctr, b} -> ctr * b.ecpm end)
       |> Enum.sum()) - Enum.at(slot_ctrs, index) * bid.ecpm

    value2 =
      Enum.zip(slot_ctrs, remove_at_index(sorted_bids, index))
      |> Enum.map(fn {ctr, b} -> ctr * b.ecpm end)
      |> Enum.sum()

    Float.round((value2 - value1) / bid.ecpm, @decimal_precision)
  end
end
