defmodule Mora.AuctionTest do
  use ExUnit.Case

  alias Mora.Auction
  alias Mora.Auction.Context

  # Deliberately unique ids: Mora.Auction.Context keeps per-bid CTR/CVR/adjustment in
  # Redis, and other test files leave those keys behind, so reusing their ids makes
  # eCPM depend on which files ran first.
  @id1 "auction_test_ad_1"
  @id2 "auction_test_ad_2"
  @id3 "auction_test_ad_3"

  @tolerance 1.0e-9

  setup do
    {:ok, _} = Context.set_system_context(%{ctr: 0.1, cvr: 0.01, adjustment: 1.0})
    :ok
  end

  describe "normalize_bids/1" do
    test "a cpm bid keeps its value as eCPM" do
      [bid] = Auction.normalize_bids([%{id: @id1, cpm: 1.5}])

      assert bid.ecpm == 1.5
    end

    test "a cpc bid is divided by the CTR" do
      [bid] = Auction.normalize_bids([%{id: @id1, cpc: 0.1}])

      assert_in_delta bid.ecpm, 0.1 / 0.1, @tolerance
    end

    test "a cpa bid is divided by the CTR and the CVR" do
      [bid] = Auction.normalize_bids([%{id: @id1, cpa: 0.01}])

      assert_in_delta bid.ecpm, 0.01 / 0.1 / 0.01, @tolerance
    end

    test "an ocpm bid converts like cpa, because it bids a target cost per action" do
      [bid] = Auction.normalize_bids([%{id: @id1, ocpm: 0.01}])

      assert_in_delta bid.ecpm, 0.01 / 0.1 / 0.01, @tolerance
    end

    test "a per-bid adjustment multiplies the eCPM" do
      {:ok, _} = Context.set_bid_context(%{id: @id1, ctx: %{adjustment: 2.0}})
      on_exit(fn -> Mora.Redix.del(Context.get_key_bid_adjustment(@id1)) end)

      [bid] = Auction.normalize_bids([%{id: @id1, cpm: 1.5}])

      assert_in_delta bid.ecpm, 3.0, @tolerance
    end

    test "an unrecognised bid shape is rejected rather than silently dropped" do
      assert_raise RuntimeError, "unknown bid type", fn ->
        Auction.normalize_bids([%{id: @id1, dpm: 1.5}])
      end
    end
  end

  describe "do_auction/1" do
    test "the number of winners is capped by the slot count" do
      pipeline = %{
        id: @id1,
        auction_type: "gsp",
        slots: ["slot1"],
        ads_biddings: [
          %{aid: @id1, bid: %{id: @id1, cpm: 1.0}},
          %{aid: @id2, bid: %{id: @id2, cpm: 2.0}},
          %{aid: @id3, bid: %{id: @id3, cpm: 3.0}}
        ]
      }

      results = Auction.do_auction(pipeline).auction_results

      assert results.req_id == @id1
      assert Enum.count(results.winning_bids) == 1
      assert hd(results.winning_bids).bid.id == @id3
    end

    test "winning bids carry a track id and the originating ad" do
      ad = %{aid: @id1, landing_spec: %{"url" => "https://example.com"}}
      ad_bidding = Map.put(ad, :bid, %{id: @id1, cpm: 1.0})

      pipeline = %{id: "req", auction_type: "gsp", slots: ["slot1"], ads_biddings: [ad_bidding]}

      [winner] = Auction.do_auction(pipeline).auction_results.winning_bids

      assert is_binary(winner.track_id)
      assert winner.bid.ad == ad
    end

    test "a missing slots key does not raise" do
      # the request schema makes slots required, but the auction must not crash on a
      # pipeline that reached it without them
      pipeline = %{id: "req", auction_type: "gsp", ads_biddings: []}

      assert Auction.do_auction(pipeline).auction_results.winning_bids == []
    end

    test "vcg prices against the supplied slot ctrs" do
      pipeline = %{
        id: @id1,
        auction_type: "vcg",
        slots: [%{id: "slot1", ctr: 1.0}, %{id: "slot2", ctr: 0.5}],
        ads_biddings: [
          %{aid: @id1, bid: %{id: @id1, cpm: 1.0}},
          %{aid: @id2, bid: %{id: @id2, cpm: 1.0}}
        ]
      }

      results = Auction.do_auction(pipeline).auction_results

      assert Enum.count(results.winning_bids) == 2
    end

    test "an unknown auction type is rejected" do
      assert_raise ArgumentError, ~r/wrong auction type/, fn ->
        Auction.do_auction(%{id: "req", auction_type: "nope", slots: [], ads_biddings: []})
      end
    end
  end

  describe "build_request/3" do
    test "normalizes slot ids and flattens nested bids" do
      ad = %{aid: @id1, landing_spec: %{"url" => "https://example.com"}}
      ad_with_bid = Map.put(ad, :bid, %{id: @id1, cpm: 1.0})
      req = Auction.build_request("req", [ad_with_bid], %{slots: ["slot1", "slot1", "slot2"]})

      assert req.id == "req"

      assert req.slots == [
               %{id: "slot1", ctr: 1.0, weight: 1.0},
               %{id: "slot2", ctr: 1.0, weight: 1.0}
             ]

      # the bid is flattened, and the ad it carries does not repeat the bid
      assert [%{id: @id1, cpm: 1.0, ad: ^ad}] = req.bids
    end

    test "accepts bids that are already flat" do
      req = Auction.build_request("req", [%{id: @id1, cpm: 1.0}], %{slots: []})

      assert [%{id: @id1, cpm: 1.0}] = req.bids
    end
  end
end
