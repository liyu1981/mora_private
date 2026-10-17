defmodule Mora.RenderTest do
  use ExUnit.Case, async: true

  alias Mora.Render

  @ad %{
    aid: "ad1",
    ad_campaign_id: "camp1",
    ad_creative_id: "cre1",
    placement: %{slot_id: "slot1"},
    landing_spec: %{"url" => "https://example.com/landing"},
    creative_spec: %{
      "width" => 300,
      "height" => 250,
      "image" => "https://example.com/i.png",
      "keywords" => ["iphone"],
      "categories" => ["electronics"]
    }
  }

  @pipeline %{
    id: "req1",
    auction_results: %{
      req_id: "req1",
      winning_bids: [
        %{
          bid: %{id: "ad1", ecpm: 2.5, ad: @ad},
          cost: 1.25,
          track_id: "track123"
        }
      ]
    }
  }

  test "renders the winning creative, landing url and cost" do
    rendered = Render.render(@pipeline)

    assert rendered["request_id"] == "req1"
    assert rendered["currency"] == "USD"
    assert [ad] = rendered["ads"]

    assert ad["ad_id"] == "ad1"
    assert ad["campaign_id"] == "camp1"
    assert ad["creative_id"] == "cre1"
    assert ad["slot_id"] == "slot1"
    assert ad["cost"] == 1.25
    assert ad["ecpm"] == 2.5
    assert ad["landing_url"] == "https://example.com/landing"
    assert ad["creative"]["image"] == "https://example.com/i.png"
  end

  test "strips the internal recall terms out of the creative" do
    [ad] = Render.render(@pipeline)["ads"]

    refute Map.has_key?(ad["creative"], "keywords")
    refute Map.has_key?(ad["creative"], "categories")
  end

  test "tags the creative with its format" do
    [ad] = Render.render(@pipeline)["ads"]

    # the ad carries no format, so it renders as the image default
    assert ad["creative"]["format"] == "image"
  end

  test "builds impression and click tracking urls from the track id" do
    [ad] = Render.render(@pipeline)["ads"]

    assert ad["track"]["impression_url"] =~ "/api/event?"
    assert ad["track"]["click_url"] =~ "/api/event?"
    assert ad["track"]["impression_url"] =~ "target_id=track123"
    assert ad["track"]["impression_url"] =~ "type=0"
    assert ad["track"]["click_url"] =~ "type=1"
  end

  test "tracking urls are site-relative unless a base url is given" do
    [relative] = Render.render(@pipeline)["ads"]
    assert String.starts_with?(relative["track"]["click_url"], "/api/event?")

    [absolute] =
      @pipeline
      |> Render.render(base_url: "https://ads.example.com/")
      |> Map.fetch!("ads")

    assert String.starts_with?(
             absolute["track"]["click_url"],
             "https://ads.example.com/api/event?"
           )
  end

  test "renders an empty ad list when nothing won" do
    rendered = Render.render(%{id: "req2", auction_results: %{winning_bids: []}})

    assert rendered["ads"] == []
    assert rendered["request_id"] == "req2"
  end

  test "tolerates a pipeline with no auction results at all" do
    assert Render.render(%{id: "req3"})["ads"] == []
  end
end
