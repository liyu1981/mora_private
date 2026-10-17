defmodule MoraWeb.Manager.TestDriveLiveTest do
  @moduledoc """
  The test-drive page, driven through the real login and the real pipeline.

  The index name is the only stub (as in the context test); recall, the
  projection, the planner, the audience filter and the auction all run for real.
  Firing tracking is mocked at the HTTP layer — a LiveView test has no listener
  on its own host, and the point at this level is that the page reports the fire
  outcome and the recorded evidence honestly, which the context tests pin
  against the real stores.

  Not async: the recall batch size lives in a Redis key, and the page writes
  through the `:ads_indexer` seam.
  """

  use MoraWeb.ConnCase, async: false

  import Mock
  import Phoenix.LiveViewTest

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

  @adp "adp_drive_ui"
  @index "test_drive_ui_ads"

  setup do
    # a fresh index per test; recall reads its page size from Redis
    Mora.OpenSearch.delete("/#{@index}")
    {:ok, _} = Mora.OpenSearch.put("/#{@index}")
    {:ok, _} = Mora.OpenSearch.put("/#{@index}/_mapping", GeneralAdsIndex.mappings())
    on_exit(fn -> Mora.OpenSearch.delete("/#{@index}") end)

    {:ok, _} = RuntimeParams.set_recall_batch_size(10)

    on_exit(fn ->
      Mora.Redix.del(RuntimeParams.key_recall_batch_size())
      Mora.Redix.del(RuntimeParams.key_recall_max_results())
    end)

    {:ok, _} =
      %AdPublisher{}
      |> AdPublisher.changeset(%{adp_id: @adp, name: @adp, enabled: true})
      |> Repo.insert()

    {:ok, account} = Campaigns.create_account(@adp, %{name: "Drive UI account", currency: "USD"})

    {:ok, campaign} =
      Campaigns.create_campaign(@adp, %{
        name: "Drive UI campaign",
        account_id: account.ad_account_id,
        objective: "reach",
        placement: %{"slot_ids" => ["slot1"]}
      })

    {:ok, creative} =
      Campaigns.create_creative(@adp, %{
        name: "Drive UI creative",
        account_id: account.ad_account_id,
        creative_spec: %{
          "keywords" => ["driveui"],
          "headline" => "Drive UI",
          "image" => "https://example.com/i.png"
        }
      })

    {:ok, ad} =
      Campaigns.create_ad(@adp, %{
        campaign_id: campaign.ad_campaign_id,
        creative_id: creative.ad_creative_id,
        cost_model: "cpm",
        landing_spec: %{"url" => "https://example.com/drive-ui"},
        budget: %{"bid" => 3.0},
        schedule: %{"from" => "2026-01-01T00:00:00Z", "to" => "2026-12-31T23:59:59Z"}
      })

    index_ad(ad)
    {:ok, _} = Budget.set_cap(%{ad_ad_id: ad.ad_ad_id, adp_id: @adp, cap_amount: 100.0})

    conn =
      post(build_conn(), "/manager/login", %{adp_id: @adp, password: "test-password"})
      |> recycle()

    {:ok, conn: conn, campaign: campaign, ad: ad}
  end

  defp index_ad(ad) do
    ad = Repo.get(AdAd, ad.ad_ad_id)
    campaign = Repo.get(AdCampaign, ad.cid)
    creative = Repo.get(AdCreative, ad.creative_id)

    doc = AdsProjector.to_document(ad, campaign, creative)
    Mora.OpenSearch.put("/#{@index}/_doc/#{doc["ad_ad_id"]}?refresh=true", doc)
  end

  defp in_index(fun) do
    with_mock(GeneralAdsIndex, [:passthrough], index_name: fn -> @index end) do
      fun.()
    end
  end

  # firing goes over HTTP via the :pixel_firer seam; a LiveView test has no
  # listener on its own host, so the seam reports a clean 200 rather than
  # mocking Finch (which Snap also uses for recall)
  defp with_pixel_fire(fun) do
    previous = Application.get_env(:mora, :pixel_firer)

    Application.put_env(:mora, :pixel_firer, fn _url ->
      %{status: :ok, http_status: 200}
    end)

    on_exit(fn -> Application.put_env(:mora, :pixel_firer, previous) end)

    fun.()
  end

  test "the page renders the request form with its defaults", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/manager/test-drive")

    assert html =~ "Test drive"
    assert html =~ "Request"
    assert html =~ "Audience profile"
    assert html =~ "Run auction"
    # the toggles are off by default: a demo must not silently reserve or fire
    assert html =~ "Reserve budget"
    assert html =~ "Fire tracking after the auction"
  end

  test "running the auction shows the funnel and a signed winner", %{conn: conn, ad: ad} do
    in_index(fn ->
      {:ok, view, _html} = live(conn, "/manager/test-drive")

      html =
        view
        |> form("#test-drive-form", %{
          slots: "slot1",
          objective: "reach",
          recall_type: "keyword",
          recall_expr: "driveui",
          user_id: "user_drive_1",
          session_id: "session_drive_1",
          auction_type: "gsp"
        })
        |> render_submit()

      # the funnel: this ad was recalled, could bid, passed budget and won
      assert html =~ ad.ad_ad_id
      assert html =~ "Recalled"
      assert html =~ "Won"
      assert html =~ "Winners (1)"

      # and the rendered winner carries the signed tracking url
      assert html =~ "/api/event"
      assert html =~ "sig="
    end)
  end

  test "a keyword nothing matches recalls nothing and the page says so", %{conn: conn} do
    in_index(fn ->
      {:ok, view, _html} = live(conn, "/manager/test-drive")

      html =
        view
        |> form("#test-drive-form", %{
          slots: "slot1",
          objective: "reach",
          recall_type: "keyword",
          recall_expr: "nothing_matches_this",
          user_id: "user_drive_2",
          session_id: "session_drive_2",
          auction_type: "gsp"
        })
        |> render_submit()

      assert html =~ "No winner"
      assert html =~ "Nothing was recalled"
    end)
  end

  test "firing tracking reports the pixel outcome and honest evidence", %{
    conn: conn,
    ad: ad
  } do
    in_index(fn ->
      {:ok, view, _html} = live(conn, "/manager/test-drive")

      html =
        with_pixel_fire(fn ->
          view
          |> form("#test-drive-form", %{
            slots: "slot1",
            objective: "reach",
            recall_type: "keyword",
            recall_expr: "driveui",
            user_id: "user_drive_3",
            session_id: "session_drive_3",
            auction_type: "gsp",
            fire_tracking: "true"
          })
          |> render_submit()
        end)

      # the fire outcome is reported per pixel
      assert html =~ "Tracking"
      assert html =~ ad.ad_ad_id
      assert html =~ "fired · HTTP 200"

      # and the evidence is honest about the consumer being async: nothing is in
      # the ledger yet, so it says so and offers a re-check rather than inventing
      # a recording
      assert html =~ "What was recorded"
      assert html =~ "Nothing in the ledger yet"
      assert html =~ "Check again"
    end)
  end

  test "re-check picks up a ledger row once the consumer has written it", %{
    conn: conn,
    ad: ad
  } do
    in_index(fn ->
      {:ok, view, _html} = live(conn, "/manager/test-drive")

      html =
        with_pixel_fire(fn ->
          view
          |> form("#test-drive-form", %{
            slots: "slot1",
            objective: "reach",
            recall_type: "keyword",
            recall_expr: "driveui",
            user_id: "user_drive_4",
            session_id: "session_drive_4",
            auction_type: "gsp",
            fire_tracking: "true"
          })
          |> render_submit()
        end)

      # the consumer has not written the ledger row yet
      assert html =~ "Nothing in the ledger yet"

      # grab a real track id from the page — the join key into the ledger — and
      # write the row the consumer would have written
      [_full, ids] = Regex.run(~r/Track ids: <span[^>]*>([^<]+)</, html)
      [track_id | _rest] = String.split(ids, ", ")

      {:ok, _} =
        Budget.record_spend(%{
          ad_ad_id: ad.ad_ad_id,
          adp_id: @adp,
          track_id: track_id,
          kind: :impression,
          amount: 0.0
        })

      html = render_click(view, "recheck")

      assert html =~ track_id
      refute html =~ "Nothing in the ledger yet"
    end)
  end

  test "the audience profile is saved to ad_users before the run", %{conn: conn} do
    in_index(fn ->
      {:ok, view, _html} = live(conn, "/manager/test-drive")

      view
      |> form("#test-drive-form", %{
        slots: "slot1",
        objective: "reach",
        recall_type: "keyword",
        recall_expr: "driveui",
        user_id: "user_with_profile",
        session_id: "session_profile",
        auction_type: "gsp",
        gender: "female",
        age_min: "25",
        age_max: "40"
      })
      |> render_submit()

      # the profile the audience filter reads was written, not overridden locally
      row = Repo.get_by(AdUser, adp_id: @adp, user_id: "user_with_profile")
      assert row.gender == "female"
      assert row.age_min == 25
      assert row.age_max == 40
    end)
  end

  test "a run with no user_id is refused rather than unattributed", %{conn: conn} do
    in_index(fn ->
      {:ok, view, _html} = live(conn, "/manager/test-drive")

      html =
        view
        |> form("#test-drive-form", %{
          slots: "slot1",
          objective: "reach",
          recall_type: "keyword",
          recall_expr: "driveui",
          user_id: "",
          session_id: "session_x",
          auction_type: "gsp"
        })
        |> render_submit()

      assert html =~ "user_id is needed"
    end)
  end
end
