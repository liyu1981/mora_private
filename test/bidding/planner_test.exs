defmodule Mora.Bidding.PlannerTest do
  use ExUnit.Case

  import Mock

  alias Mora.Bidding.Planner

  @tolerance 0.0001

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"
  @id3 "nyJIJs-CIxNB5YE5jaXKZ"
  @slot_id1 "slot1"

  test "simple ad with fixed cpm/cpc/cpa" do
    ad = %{aid: @id1, bidding: %{cpm: 0.5}}
    ad = Planner.plan(ad)
    assert ad.bid.id == @id1
    assert ad.bid.cpm == 0.5

    ad = %{aid: @id2, bidding: %{cpc: 0.03}}
    ad = Planner.plan(ad)
    assert ad.bid.id == @id2
    assert ad.bid.cpc == 0.03

    ad = %{aid: @id3, bidding: %{cpa: 0.00065}}
    ad = Planner.plan(ad)
    assert ad.bid.id == @id3
    assert ad.bid.cpa == 0.00065

    # ocpm carries the target cost per action; the auction converts it to eCPM
    ad = %{aid: @id1, bidding: %{ocpm: 12.5}}
    ad = Planner.plan(ad)
    assert ad.bid.id == @id1
    assert ad.bid.ocpm == 12.5
  end

  test "complex ad need pacing" do
    with_mocks([
      {
        Mora.Measurement.Ad,
        [:passthrough],
        query_current_bid: fn _, t ->
          case t do
            :cpm -> 0.05
            :cpc -> 0.3
            :cpa -> 6.5
          end
        end,
        query_spent: fn _, _, _ -> 50.0 end
      },
      {
        DateTime,
        [:passthrough],
        utc_now: fn -> ~U[2023-10-02 00:00:00Z] end
      }
    ]) do
      ad = %{
        aid: @id1,
        placement: %{slot_id: @slot_id1},
        bidding: %{
          budget: 700.0,
          time_range: %{from: ~U[2023-10-01 00:00:00Z], to: ~U[2023-10-07 23:59:59Z]},
          cost_bias: :cpm
        }
      }

      ad = Planner.plan(ad)
      assert ad.bid.id == @id1
      assert_in_delta(ad.bid.cpm, 0.05 * (700 / 7 / 50), @tolerance)

      ad = %{
        aid: @id1,
        placement: %{slot_id: @slot_id1},
        bidding: %{
          budget: 700.0,
          time_range: %{from: ~U[2023-10-01 00:00:00Z], to: ~U[2023-10-07 23:59:59Z]},
          cost_bias: :cpc
        }
      }

      ad = Planner.plan(ad)
      assert ad.bid.id == @id1
      assert_in_delta(ad.bid.cpc, 0.3 * (700 / 7 / 50), @tolerance)

      ad = %{
        aid: @id1,
        placement: %{slot_id: @slot_id1},
        bidding: %{
          budget: 700.0,
          time_range: %{from: ~U[2023-10-01 00:00:00Z], to: ~U[2023-10-07 23:59:59Z]},
          cost_bias: :cpa
        }
      }

      ad = Planner.plan(ad)
      assert ad.bid.id == @id1
      assert_in_delta(ad.bid.cpa, 6.5 * (700 / 7 / 50), @tolerance)
    end
  end
end
