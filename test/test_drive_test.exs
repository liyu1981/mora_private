defmodule Mora.TestDriveTest do
  @moduledoc """
  The test-drive context: the real pipeline against real Postgres, OpenSearch and
  Redis, plus the audience-profile upsert and the evidence read-back.

  Like `Mora.PipelineSmokeTest`, the index name is the only stub — the
  projection, the planner, the audience filter, the budget filter and the auction
  all run for real, because a test drive that did not run the real pipeline would
  be a lie about the only thing it exists to show.

  Not async: the recall batch size lives in a Redis key shared with other test
  modules.
  """

  use Mora.DataCase, async: false

  import Ecto.Query
  import Mock

  alias Mora.Budget
  alias Mora.Campaigns
  alias Mora.Recall.AdsProjector
  alias Mora.Recall.GeneralAdsIndex
  alias Mora.Recall.RuntimeParams
  alias Mora.Repo
  alias Mora.Repo.AdAd
  alias Mora.Repo.AdCampaign
  alias Mora.Repo.AdCreative
  alias Mora.Repo.AdPublisher
  alias Mora.Repo.AdUser
  alias Mora.TestDrive
  alias Mora.Tracking

  @adp "adp_test_drive"
  @index "test_drive_test_ads"

  setup do
    # a fresh index per test: a shared one would let a later test recall an
    # earlier test's ads, since each test's ad is a new nanoid — the pollution
    # that made a slot-filter assertion fail only in isolation
    Mora.OpenSearch.delete("/#{@index}")
    {:ok, _} = Mora.OpenSearch.put("/#{@index}")
    {:ok, _} = Mora.OpenSearch.put("/#{@index}/_mapping", GeneralAdsIndex.mappings())

    on_exit(fn -> Mora.OpenSearch.delete("/#{@index}") end)

    # recall reads its page size from Redis; seed it as mix mora.bootstrap would
    {:ok, _} = RuntimeParams.set_recall_batch_size(10)

    on_exit(fn ->
      Mora.Redix.del(RuntimeParams.key_recall_batch_size())
      Mora.Redix.del(RuntimeParams.key_recall_max_results())
    end)

    {:ok, _} =
      %AdPublisher{}
      |> AdPublisher.changeset(%{adp_id: @adp, name: @adp, enabled: true})
      |> Repo.insert()

    {:ok, account} =
      Campaigns.create_account(@adp, %{name: "Test drive account", currency: "USD"})

    {:ok, campaign} =
      Campaigns.create_campaign(@adp, %{
        name: "Test drive campaign",
        account_id: account.ad_account_id,
        objective: "reach",
        placement: %{"slot_ids" => ["slot1"]}
      })

    {:ok, creative} =
      Campaigns.create_creative(@adp, %{
        name: "Test drive creative",
        account_id: account.ad_account_id,
        creative_spec: %{
          "keywords" => ["testdrive"],
          "headline" => "Hi",
          "image" => "https://example.com/i.png"
        }
      })

    {:ok, ad} =
      Campaigns.create_ad(@adp, %{
        campaign_id: campaign.ad_campaign_id,
        creative_id: creative.ad_creative_id,
        cost_model: "cpm",
        landing_spec: %{"url" => "https://example.com/drive"},
        budget: %{"bid" => 2.0},
        schedule: %{"from" => "2026-01-01T00:00:00Z", "to" => "2026-12-31T23:59:59Z"}
      })

    {:ok, _} = index_ad(ad)

    {:ok, account: account, campaign: campaign, creative: creative, ad: ad}
  end

  # indexes the real projected document, so recall sees exactly what
  # mix mora.index_ads would produce
  defp index_ad(ad) do
    ad = Repo.get(AdAd, ad.ad_ad_id)
    campaign = Repo.get(AdCampaign, ad.cid)
    creative = Repo.get(AdCreative, ad.creative_id)

    doc = AdsProjector.to_document(ad, campaign, creative)

    Mora.OpenSearch.put("/#{@index}/_doc/#{doc["ad_ad_id"]}?refresh=true", doc)
  end

  # runs the real pipeline; only the index name is stubbed
  defp drive(params, opts \\ []) do
    with_mock(GeneralAdsIndex, [:passthrough], index_name: fn -> @index end) do
      TestDrive.run_auction(@adp, Map.merge(TestDrive.default_params(), params), opts)
    end
  end

  # a mutation re-projects its ads, and that projection must land in the scratch
  # index the test reads from. Two stubs have to be lifted for that: the index
  # name, and the :ads_indexer seam (a no-op in tests) — so the real AdsIndexer
  # runs against the mocked index, as production would. This module is
  # async: false, and ExUnit runs sync tests after async ones, so swapping the
  # app env here cannot race an async test.
  defp in_index(fun) do
    previous = Application.get_env(:mora, :ads_indexer)
    Application.put_env(:mora, :ads_indexer, Mora.Recall.AdsIndexer)

    on_exit(fn -> Application.put_env(:mora, :ads_indexer, previous) end)

    with_mock(GeneralAdsIndex, [:passthrough], index_name: fn -> @index end) do
      fun.()
    end
  end

  describe "run_auction/3" do
    test "runs the real pipeline and reports the funnel", %{ad: ad} do
      {:ok, _} = Budget.set_cap(%{ad_ad_id: ad.ad_ad_id, adp_id: @adp, cap_amount: 100.0})

      {:ok, result} = drive(%{"slots" => "slot1", "recall_expr" => "testdrive"})

      # the ad was recalled, could bid, passed budget and won
      assert result.funnel.recalled == [ad.ad_ad_id]
      assert result.funnel.bidded == [ad.ad_ad_id]
      assert result.funnel.budget_ok == [ad.ad_ad_id]
      assert result.funnel.won == [ad.ad_ad_id]
      assert result.funnel.dropped_budget == []
      assert result.funnel.dropped_no_bid == []
      assert result.funnel.dropped_auction == []

      # and the render carries a real, signed tracking url
      [winner] = result.winners
      assert winner.ad_id == ad.ad_ad_id
      assert is_binary(winner.track_id)
      assert winner.cost >= 0.0

      [rendered] = result.response["ads"]
      assert rendered["ad_id"] == ad.ad_ad_id
      assert rendered["track"]["impression_url"] =~ "/api/event"

      # the signature the pixel will verify is actually valid
      assert signed_url_verifies?(rendered["track"]["impression_url"])
    end

    test "a slot the ad is not eligible for recalls nothing", %{ad: ad} do
      {:ok, _} = Budget.set_cap(%{ad_ad_id: ad.ad_ad_id, adp_id: @adp, cap_amount: 100.0})

      {:ok, result} = drive(%{"slots" => "slot_no_one_is_eligible_for"})

      assert result.funnel.recalled == []
      assert result.winners == []
      refute ad.ad_ad_id in result.funnel.recalled
    end

    test "a paused campaign's ad is not recalled", %{campaign: campaign} do
      # the pause re-projects the ads; inside the mock, so the scratch index —
      # the one recall reads — sees the new status
      in_index(fn ->
        {:ok, _} = Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :pause)
      end)

      {:ok, result} = drive(%{"slots" => "slot1"})

      assert result.funnel.recalled == []
    end

    test "an out-of-budget ad is dropped by the filter, and the funnel says so", %{ad: ad} do
      # a zero cap: available budget is zero, so the filter drops the bid
      {:ok, _} = Budget.set_cap(%{ad_ad_id: ad.ad_ad_id, adp_id: @adp, cap_amount: 0.0})

      {:ok, result} = drive(%{"slots" => "slot1"})

      assert result.funnel.recalled == [ad.ad_ad_id]
      assert result.funnel.dropped_budget == [ad.ad_ad_id]
      assert result.funnel.won == []
      assert result.winners == []
    end

    test "reserve holds the second price for winners; off, it holds nothing", %{
      campaign: campaign,
      creative: creative,
      ad: ad
    } do
      {:ok, _} = Budget.set_cap(%{ad_ad_id: ad.ad_ad_id, adp_id: @adp, cap_amount: 100.0})

      # a second, lower-bid ad so the auction has a real second price to charge.
      # With one bidder GSP charges @last_bid_cost (0.0), so nothing would be
      # held — correct, but it would not test that money actually moves.
      {:ok, ad2} =
        Campaigns.create_ad(@adp, %{
          campaign_id: campaign.ad_campaign_id,
          creative_id: creative.ad_creative_id,
          cost_model: "cpm",
          landing_spec: %{"url" => "https://example.com/second"},
          budget: %{"bid" => 1.0},
          schedule: %{"from" => "2026-01-01T00:00:00Z", "to" => "2026-12-31T23:59:59Z"}
        })

      {:ok, _} = index_ad(ad2)
      {:ok, _} = Budget.set_cap(%{ad_ad_id: ad2.ad_ad_id, adp_id: @adp, cap_amount: 100.0})

      # off: the auction filters on budget but holds nothing
      {:ok, result} = drive(%{"slots" => "slot1"})
      refute result.reserved?
      assert Budget.cap(ad.ad_ad_id, @adp).reserved_micros == 0

      # on: the winner (the higher bid) pays the second price, and that is held
      {:ok, result} = drive(%{"slots" => "slot1", "reserve" => true})
      assert result.reserved?
      assert result.winners != []
      # the winner is the 2.0 ad; it pays ad2's 1.0, which is now held
      assert hd(result.winners).ad_id == ad.ad_ad_id
      assert Budget.cap(ad.ad_ad_id, @adp).reserved_micros == 1_000_000
    end

    test "an audience the campaign excludes is not recalled", %{account: account} do
      # a campaign that reaches only females, on different keywords
      {:ok, f_campaign} =
        Campaigns.create_campaign(@adp, %{
          name: "Female campaign",
          account_id: account.ad_account_id,
          objective: "reach",
          placement: %{"slot_ids" => ["slot1"]},
          audience_target: %{"and" => [["female", []]]}
        })

      {:ok, f_creative} =
        Campaigns.create_creative(@adp, %{
          name: "Female creative",
          account_id: account.ad_account_id,
          creative_spec: %{"keywords" => ["femaleonly"], "image" => "https://example.com/i.png"}
        })

      {:ok, f_ad} =
        Campaigns.create_ad(@adp, %{
          campaign_id: f_campaign.ad_campaign_id,
          creative_id: f_creative.ad_creative_id,
          cost_model: "cpm",
          landing_spec: %{"url" => "https://example.com/female"},
          budget: %{"bid" => 5.0},
          schedule: %{"from" => "2026-01-01T00:00:00Z", "to" => "2026-12-31T23:59:59Z"}
        })

      {:ok, _} = index_ad(f_ad)
      {:ok, _} = Budget.set_cap(%{ad_ad_id: f_ad.ad_ad_id, adp_id: @adp, cap_amount: 100.0})

      # a male profile must not reach the female-only campaign
      {:ok, _} =
        TestDrive.save_audience_profile(@adp, %{
          "user_id" => "u_male",
          "gender" => "male",
          "age_min" => "30",
          "age_max" => "40"
        })

      {:ok, result} =
        drive(%{"slots" => "slot1", "user_id" => "u_male", "recall_expr" => "femaleonly"})

      assert result.funnel.recalled == []

      # a female profile in range does
      {:ok, _} =
        TestDrive.save_audience_profile(@adp, %{
          "user_id" => "u_female",
          "gender" => "female",
          "age_min" => "30",
          "age_max" => "40"
        })

      {:ok, result} =
        drive(%{"slots" => "slot1", "user_id" => "u_female", "recall_expr" => "femaleonly"})

      assert result.funnel.recalled == [f_ad.ad_ad_id]
    end

    test "a keyword nothing matches returns an empty funnel, not an error" do
      {:ok, result} =
        drive(%{"slots" => "slot1", "recall_expr" => "no_such_keyword_anywhere"})

      assert result.funnel.recalled == []
      assert result.winners == []
      assert result.response["ads"] == []
    end

    test "a recall that is not seeded reports the failure rather than crashing" do
      Mora.Redix.del(RuntimeParams.key_recall_batch_size())

      with_mock(GeneralAdsIndex, [:passthrough], index_name: fn -> @index end) do
        assert {:error, :recall_not_seeded} =
                 TestDrive.run_auction(@adp, TestDrive.default_params())
      end
    end
  end

  describe "save_audience_profile/2" do
    test "upserts the ad_users row the audience filter reads" do
      {:ok, _} =
        TestDrive.save_audience_profile(@adp, %{
          "user_id" => "u9",
          "gender" => "female",
          "age_min" => "18",
          "age_max" => "25"
        })

      row = Repo.get_by(AdUser, adp_id: @adp, user_id: "u9")
      assert row.gender == "female"
      assert row.age_min == 18
      assert row.age_max == 25

      # a second save updates rather than duplicating (composite key)
      {:ok, _} =
        TestDrive.save_audience_profile(@adp, %{
          "user_id" => "u9",
          "gender" => "male",
          "age_min" => "",
          "age_max" => ""
        })

      assert Repo.aggregate(
               from(u in AdUser, where: u.adp_id == ^@adp and u.user_id == "u9"),
               :count
             ) == 1

      row = Repo.get_by(AdUser, adp_id: @adp, user_id: "u9")
      assert row.gender == "male"
      # a blank age is unknown, which fails every age predicate
      assert row.age_min == nil
    end

    test "the profile is tenant-scoped" do
      {:ok, _} =
        %AdPublisher{}
        |> AdPublisher.changeset(%{adp_id: "adp_test_drive_other", name: "other", enabled: true})
        |> Repo.insert()

      {:ok, _} =
        TestDrive.save_audience_profile("adp_test_drive_other", %{
          "user_id" => "u9",
          "gender" => "female"
        })

      # the same user_id under another publisher is a different row
      assert Repo.get_by(AdUser, adp_id: @adp, user_id: "u9") == nil
    end
  end

  describe "read_evidence/3" do
    test "reads the ledger rows for the track ids" do
      {:ok, _} =
        Budget.record_spend(%{
          ad_ad_id: "ad_evidence",
          adp_id: @adp,
          track_id: "track_ev_1",
          kind: :impression,
          amount: 1.5
        })

      evidence = TestDrive.read_evidence(@adp, ["track_ev_1"], [])

      assert [%{kind: :impression, amount_micros: 1_500_000, track_id: "track_ev_1"}] =
               evidence.ledger

      # the analytics copy is eventually consistent, and says so
      assert evidence.consistent == false
    end

    test "an event fired a moment ago may not be recorded yet — an empty read is not an error" do
      evidence = TestDrive.read_evidence(@adp, ["track_never_fired"], [])

      assert evidence.ledger == []
      assert evidence.consistent == false
    end

    test "with no track ids there is nothing to read, and the analytics query is skipped" do
      evidence = TestDrive.read_evidence(@adp, [], [])

      assert evidence.ledger == []
      # skipped, not queried-and-zero: the two are different answers
      assert evidence.events.available? == false
    end
  end

  describe "fire_tracking/1" do
    test "an unreachable pixel reports the failure rather than raising" do
      # port 1 on localhost refuses instantly; a demo tool must survive it
      response = %{
        "ads" => [
          %{
            "ad_id" => "ad_unreachable",
            "track" => %{
              "impression_url" => "http://127.0.0.1:1/api/event?sig=x",
              "click_url" => "http://127.0.0.1:1/api/event?sig=x"
            }
          }
        ]
      }

      [row] = TestDrive.fire_tracking(response)

      assert row.ad_id == "ad_unreachable"
      assert row.impression.status == :error
      assert row.click.status == :error
    end

    test "a response with no ads fires nothing" do
      assert TestDrive.fire_tracking(%{"ads" => []}) == []
    end
  end

  # the rendered tracking url carries a signature the pixel will actually accept
  defp signed_url_verifies?(url) do
    query = url |> URI.parse() |> Map.get(:query) |> URI.decode_query()
    sig = Map.get(query, "sig")

    # verify/2 is a boolean; only the signed fields matter to the canonical form
    is_binary(sig) and Tracking.verify(query, sig)
  end
end
