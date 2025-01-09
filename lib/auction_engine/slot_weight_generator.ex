defmodule Mora.AuctionEngine.SlotWeightGenerator do
  def linear_slot_weights(0), do: []

  def linear_slot_weights(slot_count) do
    Enum.map(1..slot_count, fn i -> 1.0 - (i - 1) / slot_count end)
  end

  def logarithmic_slot_weights(0), do: []

  def logarithmic_slot_weights(slot_count) do
    Enum.map(1..slot_count, fn i -> 1.0 / :math.pow(2, i - 1) end)
  end
end
