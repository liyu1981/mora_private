defmodule MoraApi.Controllers.ManagerTest do
  @moduledoc """
  The ads-manager HTTP surface: routing, auth, the error → status mapping, and
  tenancy over the wire.

  The write path itself is pinned in `Mora.CampaignsTest`; what matters here is
  that the API delivers those results correctly — that a 404 for a cross-tenant id
  is indistinguishable from a 404 for a missing one, that validation failures are
  422s with the failing fields named, that a stale write is a 409, and that a
  rolled-back projection is a 503 rather than a success.
  """

  use MoraApi.ConnCase, async: true

  alias Mora.Campaigns
  alias Mora.Manager.Report
  alias Mora.Repo
  alias Mora.Repo.AdPublisher
  alias Mora.TestIndexer
  alias MoraApi.Common.ApiToken

  @adp "adp_manager_api"
  @other_adp "adp_manager_api_other"

  setup %{conn: conn} do
    TestIndexer.mode(:record)
    on_exit(fn -> TestIndexer.mode(:noop) end)

    for adp <- [@adp, @other_adp] do
      {:ok, _} =
        %AdPublisher{}
        |> AdPublisher.changeset(%{adp_id: adp, name: adp, enabled: true})
        |> Repo.insert()
    end

    {:ok, account} = Campaigns.create_account(@adp, %{name: "API Account", currency: "USD"})

    # authenticate as the @adp tenant
    token = ApiToken.build_test_token(%{adp_id: @adp, source_id: "manager_api_test"})

    conn = put_req_header(conn, "authorization", "Bearer #{token}")

    {:ok, conn: conn, account: account}
  end

  defp other_tenant_conn do
    token = ApiToken.build_test_token(%{adp_id: @other_adp, source_id: "manager_api_other"})

    build_conn()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("authorization", "Bearer #{token}")
  end

  # a serving token: the kind that sits in a publisher's server config. It must
  # not be able to manage, whatever else it can do.
  defp serve_only_conn do
    token =
      ApiToken.build_test_token(%{adp_id: @adp, source_id: "serve_only", scope: "serve"})

    build_conn()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("authorization", "Bearer #{token}")
  end

  # --- auth ---------------------------------------------------------------------

  test "manager routes require a credential", %{account: account} do
    conn = build_conn() |> get("/api/v1/accounts")
    assert response(conn, 401)

    conn = build_conn() |> get("/api/v1/campaigns/#{account.ad_account_id}")
    assert response(conn, 401)
  end

  # --- token scopes (M3.4) -------------------------------------------------------

  test "a serve-only token is refused the manager with a 403 naming the scope" do
    conn = get(serve_only_conn(), "/api/v1/accounts")
    body = json_response(conn, 403)

    assert body["required_scope"] == "manage"
    assert body["error"] =~ "manage"
  end

  test "a serve-only token is refused the metrics endpoints too" do
    conn = get(serve_only_conn(), "/api/v1/metrics/summary")
    assert json_response(conn, 403)["required_scope"] == "manage"
  end

  test "a serve-only token is refused the delivery metrics too" do
    conn = get(serve_only_conn(), "/api/v1/metrics/delivery/summary")
    assert json_response(conn, 403)["required_scope"] == "manage"
  end

  test "a serve-only token is refused a manager write, not just reads" do
    conn = post(serve_only_conn(), "/api/v1/accounts", %{name: "Should not exist"})
    assert json_response(conn, 403)["required_scope"] == "manage"
  end

  # --- idempotent creates (M3.3) ------------------------------------------------

  test "a retried create with an Idempotency-Key replays rather than double-creating", %{
    conn: conn
  } do
    # idempotency state lives in Redis, which the SQL sandbox does not roll back,
    # so the key is unique per run: the property under test is that the *same*
    # key replays, not that a stale key from last run does
    key = "idem-#{Nanoid.generate()}"
    body = %{name: "Idempotent account", currency: "USD"}

    first =
      conn
      |> put_req_header("idempotency-key", key)
      |> post("/api/v1/accounts", body)

    assert json_response(first, 201)["data"]["name"] == "Idempotent account"
    first_id = json_response(first, 201)["data"]["id"]

    # the retry carries the same key and must replay the first answer
    retry =
      recycle(conn)
      |> put_req_header("idempotency-key", key)
      |> post("/api/v1/accounts", body)

    assert json_response(retry, 200)["data"]["id"] == first_id
    assert get_resp_header(retry, "x-mora-idempotent-replay") == ["true"]

    # and only one account was created
    accounts = json_response(get(conn, "/api/v1/accounts"), 200)["data"]
    assert Enum.count(accounts, &(&1["name"] == "Idempotent account")) == 1
  end

  test "without an Idempotency-Key a retry creates twice", %{conn: conn} do
    body = %{name: "Unguarded account", currency: "USD"}

    assert json_response(post(conn, "/api/v1/accounts", body), 201)
    assert json_response(post(conn, "/api/v1/accounts", body), 201)

    accounts = json_response(get(conn, "/api/v1/accounts"), 200)["data"]
    assert Enum.count(accounts, &(&1["name"] == "Unguarded account")) == 2
  end

  test "the delivery metrics are eventually consistent and say so", %{conn: conn} do
    conn = get(conn, "/api/v1/metrics/delivery/summary")
    body = json_response(conn, 200)["data"]

    # the analytics copy is never presented as billed fact
    assert body["consistent"] == false
    assert is_map(body["events"])
    assert Map.has_key?(body["events"], "impressions")
  end

  test "the delivery metrics answer per tenant, independently", %{conn: conn} do
    # each tenant gets its own 200 with its own scope; the deep scoping is pinned
    # in DeliveryReportTest against real ClickHouse — here the point is the
    # endpoint answers for both rather than leaking a shared view
    a = json_response(get(conn, "/api/v1/metrics/delivery/summary"), 200)["data"]
    b = json_response(get(other_tenant_conn(), "/api/v1/metrics/delivery/summary"), 200)["data"]

    assert a["consistent"] == false
    assert b["consistent"] == false
  end

  # --- audit trail (M3.1) -------------------------------------------------------

  test "the audit endpoint reports the manager's own writes", %{conn: conn} do
    conn = post(conn, "/api/v1/accounts", %{name: "Audited over HTTP", currency: "USD"})
    assert json_response(conn, 201)["data"]["name"] == "Audited over HTTP"

    entries = json_response(get(conn, "/api/v1/audit"), 200)["data"]
    entry = Enum.find(entries, &(&1["entity_type"] == "account" and &1["action"] == "create"))

    # the actor is the token's source_id, namespaced by the path it came through
    assert entry["actor"] == "api:manager_api_test"
    assert entry["changes"]["name"] == "Audited over HTTP"
  end

  test "the audit trail is tenant-scoped over the wire", %{conn: conn} do
    conn = post(conn, "/api/v1/accounts", %{name: "Tenant A audited", currency: "USD"})
    assert json_response(conn, 201)

    # tenant B's trail does not include tenant A's write
    other = json_response(get(other_tenant_conn(), "/api/v1/audit"), 200)["data"]
    refute Enum.any?(other, &(&1["changes"]["name"] == "Tenant A audited"))
  end

  # --- accounts -----------------------------------------------------------------

  test "account CRUD over HTTP", %{conn: conn} do
    conn = post(conn, "/api/v1/accounts", %{name: "Wire Account", currency: "USD"})
    assert json_response(conn, 201)["data"]["name"] == "Wire Account"
    account_id = json_response(conn, 201)["data"]["id"]
    assert json_response(conn, 201)["data"]["status"] == "active"

    conn = get(conn, "/api/v1/accounts/#{account_id}")
    assert json_response(conn, 200)["data"]["id"] == account_id

    conn = patch(conn, "/api/v1/accounts/#{account_id}", %{name: "Renamed"})
    assert json_response(conn, 200)["data"]["name"] == "Renamed"

    conn = get(conn, "/api/v1/accounts")
    names = json_response(conn, 200)["data"] |> Enum.map(& &1["name"])
    # the account was renamed above, so it appears under its new name
    assert "Renamed" in names
    assert "API Account" in names
  end

  test "validation failures are 422s naming the fields", %{conn: conn} do
    conn = post(conn, "/api/v1/accounts", %{currency: "USD"})
    body = json_response(conn, 422)

    assert body["error"] == "validation failed"
    assert body["details"]["name"]
  end

  # --- campaigns ----------------------------------------------------------------

  test "campaign lifecycle over HTTP: create, pause, resume, archive", %{
    conn: conn,
    account: account
  } do
    conn =
      post(conn, "/api/v1/campaigns", %{
        name: "Wire campaign",
        account_id: account.ad_account_id,
        objective: "reach",
        placement: %{"slot_ids" => ["slot1"]}
      })

    assert json_response(conn, 201)["data"]["status"] == "active"
    campaign_id = json_response(conn, 201)["data"]["id"]

    conn = post(conn, "/api/v1/campaigns/#{campaign_id}/pause")
    assert json_response(conn, 200)["data"]["status"] == "inactive"

    conn = post(conn, "/api/v1/campaigns/#{campaign_id}/resume")
    assert json_response(conn, 200)["data"]["status"] == "active"

    conn = post(conn, "/api/v1/campaigns/#{campaign_id}/archive")
    assert json_response(conn, 200)["data"]["status"] == "archived"

    # archived is terminal: a resume conflicts rather than resurrecting
    conn = post(conn, "/api/v1/campaigns/#{campaign_id}/resume")
    assert json_response(conn, 409)["error"] =~ "not allowed"

    # and a PATCH cannot smuggle a status change through
    conn = patch(conn, "/api/v1/campaigns/#{campaign_id}", %{name: "New name", status: "active"})
    assert json_response(conn, 200)["data"]["status"] == "archived"
  end

  test "a campaign that names no slot is a 422", %{conn: conn, account: account} do
    conn =
      post(conn, "/api/v1/campaigns", %{
        name: "No slot",
        account_id: account.ad_account_id,
        objective: "reach",
        placement: %{}
      })

    body = json_response(conn, 422)
    assert body["details"]["placement"]
  end

  test "a cross-tenant id is a 404 indistinguishable from a missing one", %{account: account} do
    {:ok, campaign} =
      Campaigns.create_campaign(@adp, %{
        name: "Tenant A campaign",
        account_id: account.ad_account_id,
        placement: %{"slot_id" => "slot1"}
      })

    # tenant B asks for tenant A's campaign: 404, the same as a made-up id
    conn_b = get(other_tenant_conn(), "/api/v1/campaigns/#{campaign.ad_campaign_id}")
    assert json_response(conn_b, 404)["error"] == "not found"

    conn_b = get(other_tenant_conn(), "/api/v1/campaigns/nonexistent_id")
    assert json_response(conn_b, 404)["error"] == "not found"

    # tenant B's write against tenant A's id is also a 404, not a 403 — the very
    # existence of the id is not confirmed to a caller who does not own it
    conn_b =
      patch(other_tenant_conn(), "/api/v1/campaigns/#{campaign.ad_campaign_id}", %{name: "x"})

    assert json_response(conn_b, 404)

    # the original is untouched
    assert Campaigns.get_campaign(@adp, campaign.ad_campaign_id).name == "Tenant A campaign"
  end

  # --- creatives ----------------------------------------------------------------

  test "a creative's format is accepted and returned", %{conn: conn, account: account} do
    conn =
      post(conn, "/api/v1/creatives", %{
        name: "Native card",
        account_id: account.ad_account_id,
        format: "native",
        creative_spec: %{"headline" => "Hi", "body" => "There"}
      })

    body = json_response(conn, 201)["data"]
    assert body["format"] == "native"
    assert body["creative_spec"]["headline"] == "Hi"
  end

  test "a creative missing its format's required keys is a 422", %{conn: conn, account: account} do
    conn =
      post(conn, "/api/v1/creatives", %{
        name: "Bad native",
        account_id: account.ad_account_id,
        format: "native",
        creative_spec: %{"headline" => "Hi"}
      })

    body = json_response(conn, 422)
    assert body["details"]["creative_spec"]
  end

  # --- ads and budget -----------------------------------------------------------

  test "ad create with a stale write is a 409 and a projection failure a 503", %{
    conn: conn,
    account: account
  } do
    {:ok, campaign} =
      Campaigns.create_campaign(@adp, %{
        name: "For ads",
        account_id: account.ad_account_id,
        placement: %{"slot_id" => "slot1"}
      })

    {:ok, creative} =
      Campaigns.create_creative(@adp, %{
        name: "For ads creative",
        account_id: account.ad_account_id,
        creative_spec: %{"keywords" => ["iphone"], "image" => "https://example.com/i.png"}
      })

    ad_body = %{
      campaign_id: campaign.ad_campaign_id,
      creative_id: creative.ad_creative_id,
      cost_model: "cpm",
      landing_spec: %{"url" => "https://example.com"},
      budget: %{"bid" => 1.5},
      schedule: %{"from" => "2026-01-01T00:00:00Z", "to" => "2026-12-31T00:00:00Z"}
    }

    conn = post(conn, "/api/v1/ads", ad_body)
    assert json_response(conn, 201)["data"]["status"] == "active"
    ad_id = json_response(conn, 201)["data"]["id"]

    # a stale expected_updated_at is a 409
    ad = Campaigns.get_ad(@adp, ad_id)
    stale = NaiveDateTime.to_iso8601(NaiveDateTime.add(ad.updated_at, -5, :second))

    conn =
      patch(conn, "/api/v1/ads/#{ad_id}", %{budget: %{"bid" => 2.0}, expected_updated_at: stale})

    assert json_response(conn, 409)["error"] =~ "modified"

    # a projection failure is a 503, and the write did not apply
    TestIndexer.mode(:fail)
    conn = post(conn, "/api/v1/ads/#{ad_id}/pause")
    assert response(conn, 503)
    assert Campaigns.get_ad(@adp, ad_id).status == :active
  end

  test "budget endpoints set and read the cap", %{conn: conn, account: account} do
    {:ok, campaign} =
      Campaigns.create_campaign(@adp, %{
        name: "Budget campaign",
        account_id: account.ad_account_id,
        placement: %{"slot_id" => "slot1"}
      })

    {:ok, creative} =
      Campaigns.create_creative(@adp, %{
        name: "Budget creative",
        account_id: account.ad_account_id,
        creative_spec: %{"image" => "https://example.com/i.png"}
      })

    {:ok, ad} =
      Campaigns.create_ad(@adp, %{
        campaign_id: campaign.ad_campaign_id,
        creative_id: creative.ad_creative_id,
        cost_model: "cpm",
        landing_spec: %{"url" => "https://example.com"},
        budget: %{"bid" => 1.0},
        schedule: %{"from" => "2026-01-01T00:00:00Z", "to" => "2026-12-31T00:00:00Z"}
      })

    # not budget-controlled until a cap is set, and reported as such
    conn = get(conn, "/api/v1/ads/#{ad.ad_ad_id}/budget")
    assert json_response(conn, 200)["data"]["controlled"] == false

    conn = put(conn, "/api/v1/ads/#{ad.ad_ad_id}/budget", %{cap_amount: 75.0})
    body = json_response(conn, 200)["data"]

    assert body["controlled"] == true
    assert body["cap_micros"] == 75_000_000
    assert body["cap"] == 75.0
    assert body["available_micros"] == 75_000_000
  end

  # --- metrics ------------------------------------------------------------------

  test "metrics endpoints return the tenant's numbers", %{conn: conn, account: account} do
    {:ok, campaign} =
      Campaigns.create_campaign(@adp, %{
        name: "Metrics campaign",
        account_id: account.ad_account_id,
        placement: %{"slot_id" => "slot1"}
      })

    {:ok, creative} =
      Campaigns.create_creative(@adp, %{
        name: "Metrics creative",
        account_id: account.ad_account_id,
        creative_spec: %{"image" => "https://example.com/i.png"}
      })

    {:ok, ad} =
      Campaigns.create_ad(@adp, %{
        campaign_id: campaign.ad_campaign_id,
        creative_id: creative.ad_creative_id,
        cost_model: "cpm",
        landing_spec: %{"url" => "https://example.com"},
        budget: %{"bid" => 1.0},
        schedule: %{"from" => "2026-01-01T00:00:00Z", "to" => "2026-12-31T00:00:00Z"}
      })

    {:ok, _} =
      Mora.Budget.record_spend(%{
        ad_ad_id: ad.ad_ad_id,
        ad_campaign_id: campaign.ad_campaign_id,
        adp_id: @adp,
        kind: :impression,
        amount: 4.0,
        occurred_at: DateTime.utc_now()
      })

    conn = get(conn, "/api/v1/metrics/summary")
    body = json_response(conn, 200)["data"]

    assert body["spend_micros"] == 4_000_000
    assert body["events"]["impressions"] == 1
    assert body["rates"]["ctr"] == 0.0
    assert body["freshness"]["under_reported"] == false

    conn = get(conn, "/api/v1/metrics/campaigns")
    [row | _rest] = json_response(conn, 200)["data"]

    assert row["id"] == campaign.ad_campaign_id
    assert row["name"] == "Metrics campaign"
    assert row["spend_micros"] == 4_000_000

    conn = get(conn, "/api/v1/metrics/series")
    rows = json_response(conn, 200)["data"]

    # a rolling 7*24h window day-aligns to 8 calendar days when it straddles a
    # midnight; the series is dense over the days it covers
    assert length(rows) in [Report.default_window_days(), Report.default_window_days() + 1]
  end

  test "an invalid metrics window is a 422", %{conn: conn} do
    conn = get(conn, "/api/v1/metrics/summary?from=2026-06-01&to=2026-01-01")
    assert json_response(conn, 422)["error"] =~ "from must be before to"

    conn = get(conn, "/api/v1/metrics/summary?from=2020-01-01&to=2026-01-01")
    assert json_response(conn, 422)["error"] =~ "may not exceed"
  end

  test "metrics are tenant-scoped over the wire", %{conn: conn, account: account} do
    # tenant A records spend...
    {:ok, campaign} =
      Campaigns.create_campaign(@adp, %{
        name: "Spend campaign",
        account_id: account.ad_account_id,
        placement: %{"slot_id" => "slot1"}
      })

    {:ok, creative} =
      Campaigns.create_creative(@adp, %{
        name: "Spend creative",
        account_id: account.ad_account_id,
        creative_spec: %{"image" => "https://example.com/i.png"}
      })

    {:ok, ad} =
      Campaigns.create_ad(@adp, %{
        campaign_id: campaign.ad_campaign_id,
        creative_id: creative.ad_creative_id,
        cost_model: "cpm",
        landing_spec: %{"url" => "https://example.com"},
        budget: %{"bid" => 1.0},
        schedule: %{"from" => "2026-01-01T00:00:00Z", "to" => "2026-12-31T00:00:00Z"}
      })

    {:ok, _} =
      Mora.Budget.record_spend(%{
        ad_ad_id: ad.ad_ad_id,
        ad_campaign_id: campaign.ad_campaign_id,
        adp_id: @adp,
        kind: :impression,
        amount: 9.0,
        occurred_at: DateTime.utc_now()
      })

    # ...and sees it
    a = json_response(get(conn, "/api/v1/metrics/summary"), 200)["data"]
    assert a["spend_micros"] == 9_000_000

    # tenant B sees none of it
    b = json_response(get(other_tenant_conn(), "/api/v1/metrics/summary"), 200)["data"]
    assert b["spend_micros"] == 0
    assert b["events"]["impressions"] == 0
  end
end
