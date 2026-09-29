defmodule Mora.Auction.SlotWeightGeneratorTest do
  use ExUnit.Case, async: true

  alias Mora.Auction.SlotWeightGenerator, as: Weights

  test "linear weights decrease with position" do
    assert Weights.linear_slot_weights(0) == []
    assert Weights.linear_slot_weights(1) == [1.0]

    weights = Weights.linear_slot_weights(4)
    assert length(weights) == 4
    assert weights == Enum.sort(weights, :desc)
    assert List.first(weights) == 1.0
  end

  test "logarithmic weights decrease faster than linear" do
    assert Weights.logarithmic_slot_weights(0) == []

    log = Weights.logarithmic_slot_weights(4)
    lin = Weights.linear_slot_weights(4)

    assert hd(log) == 1.0
    assert Enum.at(log, 3) < Enum.at(lin, 3)
  end

  describe "weight_slots/2" do
    test "assigns generated weights by position, keeping other fields" do
      slots = [%{id: "a", ctr: 1.0}, %{id: "b", ctr: 0.5}]

      assert [%{id: "a", weight: wa}, %{id: "b", weight: wb}] =
               Weights.weight_slots(slots, "linear")

      assert wa > wb
      assert Enum.at(weights(slots, "linear"), 0) == wa
    end

    test "an absent or unknown strategy leaves every position at 1.0" do
      slots = [%{id: "a", ctr: 1.0}, %{id: "b", ctr: 0.5}]

      assert Weights.weight_slots(slots, nil) == slots
      assert Weights.weight_slots(slots, "nonsense") == slots
    end

    defp weights(slots, strategy),
      do: Weights.weight_slots(slots, strategy) |> Enum.map(& &1.weight)
  end

  describe "weight/1" do
    test "defaults to 1.0 when absent or not positive" do
      assert Weights.weight(%{id: "a"}) == 1.0
      assert Weights.weight(%{id: "a", weight: 0}) == 1.0
      assert Weights.weight(%{id: "a", weight: -1.0}) == 1.0
      assert Weights.weight(%{id: "a", weight: nil}) == 1.0
    end

    test "returns a float for integer and float weights" do
      assert Weights.weight(%{id: "a", weight: 2}) === 2.0
      assert Weights.weight(%{id: "a", weight: 0.5}) === 0.5
    end
  end
end
