defmodule Mora.Bidding.PacingTest do
  use ExUnit.Case

  import Mock

  alias Mora.Bidding.Pacing

  @from ~U[2024-01-01 00:00:00Z]
  @to ~U[2024-01-08 00:00:00Z]
  @range %{from: @from, to: @to}

  defp with_measurement(current_bid, spent, now, fun) do
    with_mocks [
      {Mora.Measurement.Ad, [:passthrough],
       query_current_bid: fn _, _ -> current_bid end, query_spent: fn _, _, _ -> spent end},
      {DateTime, [:passthrough], utc_now: fn -> now end}
    ] do
      fun.()
    end
  end

  describe "calculate_expected_spent/2" do
    test "is proportional to elapsed time" do
      with_measurement(1.0, 0.0, ~U[2024-01-02 00:00:00Z], fn ->
        # one day into a seven day flight is a seventh of the budget
        assert_in_delta Pacing.calculate_expected_spent(700.0, @range), 100.0, 1.0e-6
      end)
    end

    test "is the whole budget at the end of the flight" do
      with_measurement(1.0, 0.0, ~U[2024-01-09 00:00:00Z], fn ->
        assert Pacing.calculate_expected_spent(100.0, @range) == 100.0
      end)
    end

    test "is the whole budget well past the end" do
      with_measurement(1.0, 0.0, ~U[2024-06-01 00:00:00Z], fn ->
        assert Pacing.calculate_expected_spent(100.0, @range) == 100.0
      end)
    end

    test "is zero before the flight starts" do
      with_measurement(1.0, 0.0, ~U[2023-12-01 00:00:00Z], fn ->
        assert Pacing.calculate_expected_spent(100.0, @range) == 0.0
      end)
    end

    test "a degenerate window does not divide by zero" do
      zero_range = %{from: @from, to: @from}

      with_measurement(1.0, 0.0, ~U[2024-01-02 00:00:00Z], fn ->
        assert Pacing.calculate_expected_spent(100.0, zero_range) == 100.0
      end)
    end
  end

  describe "pacing_multiplier/2" do
    test "is 1.0 when nothing has been spent yet" do
      # dividing by ~0 here would produce an enormous bid
      assert Pacing.pacing_multiplier(50.0, 0.0) == 1.0
    end

    test "is 1.0 when the campaign is exactly on pace" do
      assert Pacing.pacing_multiplier(50.0, 50.0) == 1.0
    end

    test "is below 1.0 when the campaign is ahead of schedule" do
      assert Pacing.pacing_multiplier(25.0, 50.0) == 0.5
    end

    test "is capped when the campaign is far behind" do
      assert Pacing.pacing_multiplier(1_000_000.0, 1.0) == Pacing.max_multiplier()
    end
  end

  describe "pacing_outcome/2" do
    test "an overspent campaign is exhausted rather than bidding a token amount" do
      assert Pacing.pacing_outcome(25.0, 50.0) == :exhausted
    end

    test "a campaign on pace still bids" do
      assert {:ok, 1.0} = Pacing.pacing_outcome(50.0, 50.0)
    end

    test "a campaign that has not spent yet still bids" do
      assert {:ok, 1.0} = Pacing.pacing_outcome(50.0, 0.0)
    end
  end

  describe "compute/1" do
    test "scales the bid by the pacing multiplier" do
      # 700 over seven days expects 100 by day one; 50 spent is behind, so x2
      with_measurement(2.0, 50.0, ~U[2024-01-02 00:00:00Z], fn ->
        assert Pacing.compute({"ad1", "slot1", 700.0, @range, :cpm}) == 4.0
      end)
    end

    test "scales up when the campaign is behind" do
      with_measurement(1.0, 25.0, ~U[2024-01-02 00:00:00Z], fn ->
        # 350 over seven days expects 50 by day one; 25 spent is behind, so x2
        assert Pacing.compute({"ad1", "slot1", 350.0, @range, :cpm}) == 2.0
      end)
    end

    test "leaves the bid alone when the campaign is exactly on pace" do
      with_measurement(2.0, 100.0, ~U[2024-01-02 00:00:00Z], fn ->
        assert Pacing.compute({"ad1", "slot1", 700.0, @range, :cpm}) == 2.0
      end)
    end

    test "bids nothing once the campaign has overspent" do
      with_measurement(1.0, 150.0, ~U[2024-01-02 00:00:00Z], fn ->
        # 700 over seven days expects 100 by day one; 150 spent is well past that
        assert Pacing.compute({"ad1", "slot1", 700.0, @range, :cpm}) == 0.0
      end)
    end

    test "does not explode when nothing has been spent" do
      with_measurement(1.0, 0.0, ~U[2024-01-02 00:00:00Z], fn ->
        assert Pacing.compute({"ad1", "slot1", 100.0, @range, :cpm}) == 1.0
      end)
    end

    test "is bounded when the campaign is far behind" do
      with_measurement(1.0, 0.01, ~U[2024-01-02 00:00:00Z], fn ->
        bid = Pacing.compute({"ad1", "slot1", 700.0, @range, :cpm})

        assert bid == Pacing.max_multiplier()
      end)
    end
  end
end
