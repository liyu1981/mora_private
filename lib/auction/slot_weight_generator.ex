defmodule Mora.Auction.SlotWeightGenerator do
  @moduledoc """
  Position weights for a set of slots.

  A slot's weight scales how much a bid is worth in it. Without weighting every
  position is worth the same, so an ad pays the same for the top slot as for a
  buried one. Weights are applied by `Mora.Auction.Algorithm.GSP` when ranking and
  when pricing, and by `Mora.Auction.Algorithm.VCG` through the slot CTR.
  """

  @strategies ~w(linear logarithmic)

  @doc "The supported weighting strategies."
  def strategies, do: @strategies

  @doc """
  Assigns generated weights to `slots`, by position.

  The first slot in the list is the most valuable. Slots keep any `ctr` they already
  carry. An unknown or absent strategy leaves the slots untouched, which means every
  position is weighted 1.0 and the auction behaves as if positions did not matter.
  """
  @spec weight_slots([map()], String.t() | nil) :: [map()]
  def weight_slots(slots, strategy) when is_list(slots) do
    if strategy in @strategies do
      weights = generate(strategy, length(slots))

      slots
      |> Enum.with_index()
      |> Enum.map(fn {slot, index} -> Map.put(slot, :weight, Enum.at(weights, index, 1.0)) end)
    else
      slots
    end
  end

  def weight_slots(slots, _strategy), do: slots

  @doc "Generates `count` weights for the given strategy, highest first."
  @spec generate(String.t(), non_neg_integer()) :: [float()]
  def generate("linear", count), do: linear_slot_weights(count)
  def generate("logarithmic", count), do: logarithmic_slot_weights(count)
  def generate(_strategy, _count), do: []

  def linear_slot_weights(0), do: []

  def linear_slot_weights(slot_count) do
    Enum.map(1..slot_count, fn i -> 1.0 - (i - 1) / slot_count end)
  end

  def logarithmic_slot_weights(0), do: []

  def logarithmic_slot_weights(slot_count) do
    Enum.map(1..slot_count, fn i -> 1.0 / :math.pow(2, i - 1) end)
  end

  @doc "The weight of a slot, defaulting to 1.0."
  @spec weight(map()) :: float()
  def weight(slot) do
    case Map.get(slot, :weight) do
      w when is_float(w) and w > 0 -> w
      w when is_integer(w) and w > 0 -> w * 1.0
      _ -> 1.0
    end
  end
end
