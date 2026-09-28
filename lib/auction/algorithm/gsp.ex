defmodule Mora.Auction.Algorithm.GSP do
  alias Mora.Auction.Contract
  alias Mora.Auction.SlotWeightGenerator, as: Weights
  alias Mora.Auction.Types, as: T

  @last_bid_cost 0.0

  @spec do_auction(T.auction_request()) :: T.auction_results()
  def do_auction(req) do
    do_second_price_auction(req)
  end

  defp do_second_price_auction(%{bids: []} = req) do
    empty_result(req)
  end

  defp do_second_price_auction(%{slots: []} = req) do
    empty_result(req)
  end

  defp do_second_price_auction(req) do
    slots = Contract.normalize_slots(req.slots)

    # Each slot is filled in the order it was requested, taking the highest bid by
    # weighted eCPM for that position. A winner pays the second-highest eCPM available
    # to that slot, *discounted by the slot's weight* — a position worth less is
    # charged less. With every weight at 1.0 this is ordinary second price.
    #
    # Note that a weight uniform across the slot's bids cannot change which bid wins
    # that slot; it only changes the price. Reordering would need a per-(ad, slot)
    # weight, which Mora does not carry yet.
    {winners, _remaining} =
      Enum.map_reduce(slots, req.bids, fn slot, remaining ->
        fill_slot(slot, remaining)
      end)

    %{
      id: Nanoid.generate(),
      req_id: req.id,
      winning_bids: winners |> Enum.reject(&is_nil/1)
    }
  end

  defp fill_slot(_slot, []), do: {nil, []}

  defp fill_slot(slot, remaining) do
    weight = Weights.weight(slot)
    winner = Enum.max_by(remaining, &weighted(weight, &1))
    rest = List.delete(remaining, winner)

    {%{bid: winner, track_id: Nanoid.generate(), cost: price(weight, rest)}, rest}
  end

  defp empty_result(req) do
    %{id: Nanoid.generate(), req_id: req.id, winning_bids: []}
  end

  # The price a winner pays for this slot: the next best eCPM competing for it,
  # discounted by the slot's weight.
  defp price(_weight, []), do: @last_bid_cost

  defp price(weight, remaining) do
    best_competitor = Enum.max_by(remaining, &Map.get(&1, :ecpm, 0.0))
    weight * Map.get(best_competitor, :ecpm, 0.0)
  end

  defp weighted(weight, bid), do: weight * Map.get(bid, :ecpm, 0.0)
end
