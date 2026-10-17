defmodule Mora.Recall.AdsProjectorTest do
  use ExUnit.Case, async: true

  alias Mora.Recall.AdsProjector

  @ad %{
    ad_ad_id: "ad1",
    adp_id: "adp1",
    cid: "camp1",
    creative_id: "cre1",
    status: :active,
    cost_model: :cpm,
    landing_spec: %{"url" => "https://example.com"},
    budget: %{"bid" => 1.5, "cost_model" => "cpm"},
    schedule: %{}
  }

  @campaign %{
    ad_campaign_id: "camp1",
    objective: "reach",
    status: :active,
    placement: %{"slot_id" => "slot1"},
    audience_target: %{}
  }

  @creative %{
    ad_creative_id: "cre1",
    creative_spec: %{"keywords" => ["iphone"], "categories" => ["electronics"]}
  }

  describe "to_document/3" do
    test "inherits objective, placement and audience_target from the campaign" do
      doc = AdsProjector.to_document(@ad, @campaign, @creative)

      assert doc["ad_ad_id"] == "ad1"
      assert doc["ad_campaign_id"] == "camp1"
      assert doc["objective"] == "reach"
      assert doc["placement"] == %{"slot_id" => "slot1"}
      assert doc["audience_target"] == %{}
      assert doc["landing_spec"] == %{"url" => "https://example.com"}
    end

    test "carries the recall terms and the creative spec" do
      doc = AdsProjector.to_document(@ad, @campaign, @creative)

      assert doc["keywords"] == ["iphone"]
      assert doc["categories"] == ["electronics"]
      assert doc["creative_spec"]["keywords"] == ["iphone"]
      # a creative with no format projects as the image default
      assert doc["format"] == "image"
    end

    test "tolerates a missing campaign or creative" do
      doc = AdsProjector.to_document(@ad, nil, nil)

      assert doc["objective"] == nil
      assert doc["slots"] == []
      assert doc["keywords"] == []
      assert doc["creative_spec"] == %{}
    end
  end

  describe "status/2" do
    test "is active only when both the ad and its campaign are" do
      assert AdsProjector.status(@ad, @campaign) == "active"
    end

    test "an inactive campaign makes the ad non-recallable" do
      inactive = %{@campaign | status: :inactive}
      assert AdsProjector.status(@ad, inactive) == "inactive"
    end

    test "an inactive ad is not recallable" do
      assert AdsProjector.status(%{@ad | status: :inactive}, @campaign) == "inactive"
    end
  end

  describe "slots/1" do
    test "derives slots from a single slot_id" do
      assert AdsProjector.slots(%{placement: %{"slot_id" => "s1"}}) == ["s1"]
    end

    test "derives slots from a slot_id list" do
      assert AdsProjector.slots(%{placement: %{"slot_ids" => ["s1", "s2"]}}) == ["s1", "s2"]
      assert AdsProjector.slots(%{placement: %{"slots" => ["s3"]}}) == ["s3"]
    end

    test "is empty when there is no placement" do
      assert AdsProjector.slots(nil) == []
      assert AdsProjector.slots(%{placement: %{}}) == []
    end
  end

  describe "bidding/1" do
    test "a fixed bid becomes a single cost key" do
      assert AdsProjector.bidding(@ad) == %{"cpm" => 1.5}
    end

    test "a cpa bid keys on cpa" do
      ad = %{@ad | cost_model: :cpa}
      assert AdsProjector.bidding(ad) == %{"cpa" => 1.5}
    end

    test "a budget with a time range becomes a paced bid" do
      ad = %{
        @ad
        | cost_model: :cpc,
          budget: %{
            "amount" => 500.0,
            "start_at" => "2024-01-01T00:00:00Z",
            "end_at" => "2030-01-01T00:00:00Z",
            "cost_model" => "cpc"
          }
      }

      assert AdsProjector.bidding(ad) == %{
               "budget" => 500.0,
               "time_range" => %{
                 "from" => "2024-01-01T00:00:00Z",
                 "to" => "2030-01-01T00:00:00Z"
               },
               "cost_bias" => "cpc"
             }
    end

    test "an ocpm bid keys on ocpm" do
      ad = %{@ad | cost_model: :ocpm}
      assert AdsProjector.bidding(ad) == %{"ocpm" => 1.5}
    end

    test "an unusable cost model yields no bid rather than a wrong one" do
      ad = %{@ad | cost_model: :bogus}
      assert AdsProjector.bidding(ad) == %{}
    end

    test "a budget without a time range is not a paced bid" do
      ad = %{@ad | budget: %{"amount" => 500.0}}
      assert AdsProjector.bidding(ad) == %{}
    end
  end
end
