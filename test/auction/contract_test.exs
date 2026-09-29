defmodule Mora.Auction.ContractTest do
  use ExUnit.Case, async: true

  alias Mora.Auction.Contract
  alias Mora.Bidding.Planner

  describe "from_hit/1" do
    test "projects a Snap-style hit into the planner's expected shape" do
      hit = %{
        id: "ad1",
        source: %{
          "adp_id" => "adp1",
          "ad_campaign_id" => "camp1",
          "objective" => "reach",
          "slots" => ["slot1", "slot2"],
          "status" => "active",
          "placement" => %{"slot_id" => "slot1"},
          "audience_target" => %{},
          "landing_spec" => %{"url" => "https://example.com"},
          "bidding" => %{"budget" => 100.0, "cost_bias" => "cpm"}
        }
      }

      ad = Contract.from_hit(hit)

      # this is the shape Mora.Bidding.Planner matches on
      assert ad.aid == "ad1"
      assert ad.adp_id == "adp1"
      assert ad.placement == %{slot_id: "slot1"}
      assert ad.bidding == %{budget: 100.0, cost_bias: :cpm}

      assert ad.slots == [
               %{id: "slot1", ctr: 1.0, weight: 1.0},
               %{id: "slot2", ctr: 1.0, weight: 1.0}
             ]

      assert ad.target_spec == :all
    end

    test "accepts a bare document map" do
      ad = Contract.from_source(%{"ad_ad_id" => "ad2", "adp_id" => "adp1"})
      assert ad.aid == "ad2"
      assert ad.slots == []
      assert ad.target_spec == :all
    end

    test "raises when the document has no ad id" do
      assert_raise ArgumentError, ~r/ad document has no ad_ad_id/, fn ->
        Contract.from_source(%{"adp_id" => "adp1"})
      end
    end

    test "raises on an unrecognised audience_target so the ad is dropped, not widened" do
      assert_raise ArgumentError, ~r/unrecognised audience_target/, fn ->
        Contract.from_source(%{"ad_ad_id" => "ad3", "audience_target" => %{"nope" => 1}})
      end
    end
  end

  describe "normalize_slots/1" do
    test "accepts ids, string-keyed maps and atom-keyed maps" do
      assert Contract.normalize_slots(["a"]) == [%{id: "a", ctr: 1.0, weight: 1.0}]
      assert Contract.normalize_slots([%{"id" => "a"}]) == [%{id: "a", ctr: 1.0, weight: 1.0}]
      assert Contract.normalize_slots([%{id: "a"}]) == [%{id: "a", ctr: 1.0, weight: 1.0}]

      assert Contract.normalize_slots([%{id: "a", ctr: 0.5}]) == [
               %{id: "a", ctr: 0.5, weight: 1.0}
             ]

      assert Contract.normalize_slots([%{id: "a", weight: 0.5}]) == [
               %{id: "a", ctr: 1.0, weight: 0.5}
             ]
    end

    test "de-duplicates while preserving order" do
      assert Contract.normalize_slots(["b", "a", "b"]) == [
               %{id: "b", ctr: 1.0, weight: 1.0},
               %{id: "a", ctr: 1.0, weight: 1.0}
             ]
    end

    test "handles nil, empty and single non-list input" do
      assert Contract.normalize_slots(nil) == []
      assert Contract.normalize_slots("") == []
      assert Contract.normalize_slots("a") == [%{id: "a", ctr: 1.0, weight: 1.0}]
    end
  end

  describe "normalize_bidding/1" do
    test "a fixed bid becomes an atom-keyed map the planner matches" do
      assert Contract.normalize_bidding(%{"cpm" => 1.5}) == %{cpm: 1.5}
      assert Contract.normalize_bidding(%{"cpc" => 3}) == %{cpc: 3.0}
      assert Contract.normalize_bidding(nil) == %{}
    end

    test "a paced bid gains atom keys, an atom cost_bias and parsed DateTimes" do
      result =
        Contract.normalize_bidding(%{
          "budget" => 700,
          "time_range" => %{
            "from" => "2023-10-01T00:00:00Z",
            "to" => "2023-10-07T23:59:59Z"
          },
          "cost_bias" => "cpm"
        })

      assert result.budget == 700.0
      assert result.cost_bias == :cpm
      assert %DateTime{} = result.time_range.from
      assert %DateTime{} = result.time_range.to
    end

    test "only present keys are emitted, so a partial spec does not half-match the planner" do
      assert Contract.normalize_bidding(%{"budget" => 10}) == %{budget: 10.0}
      assert Contract.normalize_bidding(%{"cost_bias" => "nope"}) == %{}
    end
  end

  describe "planner interoperability" do
    # The real bug this guards: Planner matches on %{aid:, placement: %{slot_id:},
    # bidding: %{budget:, time_range:, cost_bias:}}, but a raw OpenSearch document has
    # none of those keys, so every recalled ad raised FunctionClauseError.
    test "a realistic recalled ad is accepted by Mora.Bidding.Planner" do
      hit = %{
        id: "ad1",
        source: %{
          "adp_id" => "adp1",
          "objective" => "reach",
          "slots" => ["slot1"],
          "placement" => %{"slot_id" => "slot1"},
          "bidding" => %{
            "budget" => 700,
            "time_range" => %{"from" => "2023-10-01T00:00:00Z", "to" => "2023-10-07T23:59:59Z"},
            "cost_bias" => "cpm"
          }
        }
      }

      ad = Planner.plan(Contract.from_hit(hit))

      assert ad.bid.id == "ad1"
      assert is_float(ad.bid.cpm)
    end

    test "a fixed-bid recalled ad is accepted too" do
      hit = %{id: "ad2", source: %{"adp_id" => "adp1", "bidding" => %{"cpc" => 0.03}}}

      ad = Planner.plan(Contract.from_hit(hit))

      assert ad.bid.id == "ad2"
      assert ad.bid.cpc == 0.03
    end
  end

  describe "to_expr/1" do
    test "absent or empty target means everyone" do
      assert Contract.to_expr(nil) == :all
      assert Contract.to_expr("") == :all
      assert Contract.to_expr(%{}) == :all
    end

    test "converts stored JSON targeting into expression tuples" do
      # leaves are {name, args} tuples, stored as two-element arrays
      assert Contract.to_expr(%{"and" => [["or", [["male", []], ["female", []]]]]}) ==
               {:and, [{:or, [{"male", []}, {"female", []}]}]}

      assert Contract.to_expr(%{"not" => ["male", []]}) == {:not, {"male", []}}

      assert Contract.to_expr(%{"or" => [["age_between", [18, 25]], ["male", []]]}) ==
               {:or, [{"age_between", [18, 25]}, {"male", []}]}
    end

    test "passes tuples through untouched" do
      assert Contract.to_expr({:and, ["male"]}) == {:and, ["male"]}
    end
  end
end
