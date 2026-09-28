defmodule Mora.PipelineSmokeTest do
  @moduledoc """
  Runs the whole ad-serving pipeline against real Postgres and OpenSearch.

  Deliberately free of mocks. The unit tests mock the query layer, and that is
  exactly how a string-vs-atom field name, a `{:ok, map}` return-shape mismatch and a
  planner shape mismatch all survived review and reached production code. This test
  is the backstop: if the pieces stop fitting together, it fails.

  Needs the infrastructure from `docker compose up -d` and an index built by
  `mix mora.index_ads`. It creates its own scratch index and cleans up after itself.
  """

  use ExUnit.Case

  import Mock

  alias Mora.Auction.Contract
  alias Mora.OpenSearch.GeneralAdsIndex
  alias Mora.Recall.RuntimeParams

  @adp_id "adp_smoke"
  @index "pipeline_smoke_test_ads"

  @ads [
    %{
      "_id" => "smoke_iphone_1",
      "ad_ad_id" => "smoke_iphone_1",
      "adp_id" => @adp_id,
      "ad_campaign_id" => "smoke_camp_iphone",
      "ad_creative_id" => "smoke_cre_iphone",
      "objective" => "reach",
      "status" => "active",
      "slots" => ["slot1"],
      "keywords" => ["iphone"],
      "categories" => ["electronics"],
      "creative_spec" => %{"image" => "https://example.com/i.png", "headline" => "iPhone"},
      "landing_spec" => %{"url" => "https://example.com/iphone"},
      "bidding" => %{"cpm" => 3.0}
    },
    %{
      "_id" => "smoke_iphone_2",
      "ad_ad_id" => "smoke_iphone_2",
      "adp_id" => @adp_id,
      "ad_campaign_id" => "smoke_camp_iphone",
      "ad_creative_id" => "smoke_cre_iphone",
      "objective" => "reach",
      "status" => "active",
      "slots" => ["slot1"],
      "keywords" => ["iphone"],
      "categories" => ["electronics"],
      "creative_spec" => %{"image" => "https://example.com/p.png", "headline" => "iPhone Pro"},
      "landing_spec" => %{"url" => "https://example.com/iphone-pro"},
      "bidding" => %{"cpm" => 7.0}
    },
    %{
      "_id" => "smoke_washer_1",
      "ad_ad_id" => "smoke_washer_1",
      "adp_id" => @adp_id,
      "ad_campaign_id" => "smoke_camp_washer",
      "ad_creative_id" => "smoke_cre_washer",
      "objective" => "conversion",
      "status" => "active",
      "slots" => ["slot2"],
      "keywords" => ["washer"],
      "categories" => ["appliances"],
      "creative_spec" => %{"image" => "https://example.com/w.png", "headline" => "Washer"},
      "landing_spec" => %{"url" => "https://example.com/washer"},
      # a paced bid: budget + time range + cost basis
      "bidding" => %{
        "budget" => 500.0,
        "time_range" => %{
          "from" => "2024-01-01T00:00:00Z",
          "to" => "2030-12-31T23:59:59Z"
        },
        "cost_bias" => "cpa"
      }
    }
  ]

  setup_all do
    Mora.OpenSearch.delete("/#{@index}")
    {:ok, _} = Mora.OpenSearch.put("/#{@index}")
    {:ok, _} = Mora.OpenSearch.put("/#{@index}/_mapping", GeneralAdsIndex.mappings())

    for ad <- @ads do
      {_id, doc} = Map.pop!(ad, "_id")
      {:ok, _} = Mora.OpenSearch.put("/#{@index}/_doc/#{_id}?refresh=true", doc)
    end

    on_exit(fn -> Mora.OpenSearch.delete("/#{@index}") end)

    :ok
  end

  setup do
    # Seed everything this test reads from Redis. Other test modules call FLUSHDB on
    # the shared test database, so relying on leftover keys makes this test
    # order-dependent.
    {:ok, _} = RuntimeParams.set_recall_batch_size(2)
    {:ok, _} = Mora.Auction.Context.set_system_context(%{ctr: 0.1, cvr: 0.01, adjustment: 1.0})

    on_exit(fn ->
      Mora.Redix.del(RuntimeParams.key_recall_batch_size())
      Mora.Redix.del(Mora.Auction.Context.get_key_system_ctr())
      Mora.Redix.del(Mora.Auction.Context.get_key_system_cvr())
    end)

    :ok
  end

  # Only the index *name* is stubbed, so this test can use a scratch index without
  # touching real data. The search, the mapping, the projection, the planner and the
  # auction all run for real.
  defp in_scratch_index(fun) do
    with_mock(Mora.OpenSearch.GeneralAdsIndex, [:passthrough], index_name: fn -> @index end) do
      fun.()
    end
  end

  defp run(overrides) do
    %{
      adp_id: @adp_id,
      objective: "reach",
      recall: %{type: "keyword", expr: ["iphone"]},
      recall_query: nil,
      slots: ["slot1"],
      user_id: "user_smoke",
      session_id: "session_smoke",
      auction_type: "gsp",
      id: Nanoid.generate()
    }
    |> Map.merge(overrides)
    |> Mora.Recall.recall_ads()
    |> Mora.Bidding.place_bids()
    |> Mora.Auction.do_auction()
  end

  test "a keyword recall pages through the index and auctions the candidates" do
    in_scratch_index(fn ->
      # the page size is 2 and there are 2 matching reach ads, so this exercises
      # search_after paging for real
      pipeline = run(%{})

      assert length(pipeline.ads_recalled) == 2

      # every recalled ad is in the canonical shape, so the planner can bid on it
      for ad <- pipeline.ads_recalled do
        assert ad.aid in ~w(smoke_iphone_1 smoke_iphone_2)
        assert ad.adp_id == @adp_id
        assert is_list(ad.slots)
        assert is_map(ad.creative_spec)
      end

      assert length(pipeline.ads_biddings) == 2

      # the higher eCPM wins and pays the second price
      assert [winner] = pipeline.auction_results.winning_bids
      assert winner.bid.id == "smoke_iphone_2"
      assert_in_delta winner.cost, 3.0, 1.0e-6
      assert winner.bid.ad.aid == "smoke_iphone_2"
    end)
  end

  test "two slots produce two winners" do
    in_scratch_index(fn ->
      pipeline = run(%{slots: ["slot1", "slot2"]})

      assert length(pipeline.auction_results.winning_bids) == 2
    end)
  end

  test "a paused ad is not recallable" do
    # status is part of the mandatory clauses, so an inactive document never surfaces
    doc = %{
      "ad_ad_id" => "smoke_inactive",
      "adp_id" => @adp_id,
      "ad_campaign_id" => "smoke_camp_iphone",
      "objective" => "reach",
      "status" => "inactive",
      "slots" => ["slot1"],
      "keywords" => ["iphone"],
      "bidding" => %{"cpm" => 100.0}
    }

    {:ok, _} = Mora.OpenSearch.put("/#{@index}/_doc/smoke_inactive?refresh=true", doc)

    in_scratch_index(fn ->
      pipeline = run(%{})

      refute "smoke_inactive" in Enum.map(pipeline.ads_recalled, & &1.aid)
    end)
  after
    Mora.OpenSearch.delete("/#{@index}/_doc/smoke_inactive?refresh=true")
  end

  test "a paced bid reaches the planner as a budget bid" do
    in_scratch_index(fn ->
      pipeline =
        run(%{
          objective: "conversion",
          recall: %{type: "keyword", expr: ["washer"]},
          slots: ["slot2"]
        })

      assert [ad] = pipeline.ads_recalled
      assert ad.bidding.cost_bias == :cpa
      assert is_float(ad.bidding.budget)

      # a cpa bid is paced; eCPM is attached later by Mora.Auction.normalize_bids
      assert [bid] = pipeline.ads_biddings
      assert is_float(bid.bid.cpa)
    end)
  end

  test "slots are OR-ed, so a request for both slots recalls ads for either slot" do
    in_scratch_index(fn ->
      pipeline =
        run(%{
          objective: "reach",
          recall: %{
            type: "custom_query",
            query: %{
              "bool" => %{
                "should" => [
                  %{"match" => %{"keywords" => "iphone"}},
                  %{"match" => %{"keywords" => "washer"}}
                ],
                "minimum_should_match" => 1
              }
            }
          },
          slots: ["slot1", "slot2"]
        })

      # the washer ad is objective=conversion, so only the two reach ads match; the
      # point is that both slot terms were OR-ed rather than AND-ed
      assert Enum.map(pipeline.ads_recalled, & &1.aid) |> Enum.sort() ==
               ["smoke_iphone_1", "smoke_iphone_2"]
    end)
  end

  test "the rendered response is usable by a caller" do
    in_scratch_index(fn ->
      rendered = Mora.Render.render(run(%{}), source_id: "smoke")

      assert [ad] = rendered["ads"]
      assert ad["ad_id"] == "smoke_iphone_2"
      assert ad["creative"]["headline"] == "iPhone Pro"
      assert ad["landing_url"] == "https://example.com/iphone-pro"
      assert ad["track"]["impression_url"] =~ "target_id="
      assert ad["track"]["impression_url"] =~ "adp_id=#{@adp_id}"
    end)
  end

  test "the contract round-trips a real OpenSearch document into a planner bid" do
    hit = %{id: "smoke_iphone_1", source: Map.delete(@ads |> Enum.at(0), "_id")}

    ad = Contract.from_hit(hit)
    bid = Mora.Bidding.Planner.plan(ad)

    assert bid.aid == "smoke_iphone_1"
    assert bid.bid.cpm == 3.0
  end
end
