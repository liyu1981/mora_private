defmodule Mora.Auction.SlotWeightGeneratorTest do
  use ExUnit.Case

  alias Mora.Auction.SlotWeightGenerator

  test "linear_slot_weights" do
    assert SlotWeightGenerator.linear_slot_weights(1) == [1.0]
    assert SlotWeightGenerator.linear_slot_weights(2) == [1.0, 0.5]

    assert SlotWeightGenerator.linear_slot_weights(3) == [
             1.0,
             0.6666666666666667,
             0.33333333333333337
           ]

    assert SlotWeightGenerator.linear_slot_weights(4) == [1.0, 0.75, 0.5, 0.25]
  end

  test "logarithmic_slot_weights" do
    assert SlotWeightGenerator.logarithmic_slot_weights(1) == [1.0]
    assert SlotWeightGenerator.logarithmic_slot_weights(2) == [1.0, 0.5]
    assert SlotWeightGenerator.logarithmic_slot_weights(3) == [1.0, 0.5, 0.25]
    assert SlotWeightGenerator.logarithmic_slot_weights(4) == [1.0, 0.5, 0.25, 0.125]
    assert SlotWeightGenerator.logarithmic_slot_weights(5) == [1.0, 0.5, 0.25, 0.125, 0.0625]
  end
end
