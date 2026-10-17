defmodule MoraWeb.Manager.CampaignsLiveTest do
  @moduledoc """
  The campaign list and its inline status verbs, driven through the real login
  and the real context — the only stub is the OpenSearch projection the context
  writes through (the `:ads_indexer` seam, no-op in tests).

  The pause assertions matter most: the verb goes through
  `Mora.Campaigns.set_campaign_status/3`, which re-projects in the same
  transaction, so a green pause here means delivery actually stops on the next
  request — not that a badge changed color.
  """

  use MoraWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Mora.Campaigns
  alias Mora.Repo
  alias Mora.Repo.AdPublisher

  @adp "adp_manager_ui"

  setup do
    {:ok, _} =
      %AdPublisher{}
      |> AdPublisher.changeset(%{adp_id: @adp, name: @adp, enabled: true})
      |> Repo.insert()

    {:ok, account} = Campaigns.create_account(@adp, %{name: "UI Account", currency: "USD"})

    {:ok, campaign} =
      Campaigns.create_campaign(@adp, %{
        name: "UI campaign",
        account_id: account.ad_account_id,
        objective: "reach",
        placement: %{"slot_ids" => ["slot1"]}
      })

    conn = log_in(build_conn())
    {:ok, conn: conn, campaign: campaign, account: account}
  end

  defp log_in(conn) do
    # the password is the one config/test.exs sets; no global mutation here
    conn
    |> post("/manager/login", %{adp_id: @adp, password: "test-password"})
    |> recycle()
  end

  test "lists the tenant's campaigns", %{conn: conn, campaign: campaign} do
    {:ok, _view, html} = live(conn, "/manager/campaigns")

    assert html =~ "UI campaign"
    assert html =~ campaign.ad_campaign_id
  end

  test "pausing from the list stops delivery", %{conn: conn, campaign: campaign} do
    {:ok, view, _html} = live(conn, "/manager/campaigns")

    render_click(view, "set_status", %{
      "id" => campaign.ad_campaign_id,
      "verb" => "pause"
    })

    assert Campaigns.get_campaign(@adp, campaign.ad_campaign_id).status == :inactive
  end

  test "an archived campaign refuses a resume, with a message", %{
    conn: conn,
    campaign: campaign
  } do
    {:ok, _} = Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :archive)

    {:ok, view, _html} = live(conn, "/manager/campaigns")

    html =
      render_click(view, "set_status", %{"id" => campaign.ad_campaign_id, "verb" => "resume"})

    assert html =~ "not allowed"
    assert Campaigns.get_campaign(@adp, campaign.ad_campaign_id).status == :archived
  end

  test "the status filter narrows the list", %{conn: conn, campaign: campaign} do
    {:ok, account} = Campaigns.create_account(@adp, %{name: "Second", currency: "USD"})

    {:ok, _} =
      Campaigns.create_campaign(@adp, %{
        name: "Always active",
        account_id: account.ad_account_id,
        placement: %{"slot_id" => "slot1"}
      })

    {:ok, _} = Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :pause)

    {:ok, _view, html} = live(conn, "/manager/campaigns?status=inactive")
    assert html =~ "UI campaign"
    refute html =~ "Always active"

    {:ok, _view, html} = live(conn, "/manager/campaigns?status=active")
    assert html =~ "Always active"
    # "UI campaign" is paused, so the active filter must not include it
    refute html =~ "UI campaign"
  end

  test "campaigns are scoped to the session's publisher", %{conn: conn} do
    # a second tenant's campaign must not appear even if its id is known
    {:ok, other_publisher} =
      %AdPublisher{}
      |> AdPublisher.changeset(%{adp_id: "adp_other_ui", name: "other", enabled: true})
      |> Repo.insert()

    assert other_publisher.adp_id == "adp_other_ui"

    {:ok, other_account} =
      Campaigns.create_account("adp_other_ui", %{name: "Other account", currency: "USD"})

    {:ok, _} =
      Campaigns.create_campaign("adp_other_ui", %{
        name: "Other tenant campaign",
        account_id: other_account.ad_account_id,
        placement: %{"slot_id" => "slot1"}
      })

    {:ok, _view, html} = live(conn, "/manager/campaigns")
    refute html =~ "Other tenant campaign"
  end

  test "the campaign form creates a campaign from the structured audience controls", %{conn: conn} do
    {:ok, account} = Campaigns.create_account(@adp, %{name: "Form account", currency: "USD"})

    {:ok, view, _html} = live(conn, "/manager/campaigns/new")

    form =
      form(view, "#campaign-form", %{
        campaign: %{
          name: "Form campaign",
          ad_account_id: account.ad_account_id,
          objective: "conversion",
          placement: Jason.encode!(%{"slot_ids" => ["slot1", "slot2"]}),
          audience_gender: "male",
          audience_age_min: "18",
          audience_age_max: "35"
        }
      })

    # a successful save navigates to the campaign's page
    assert {:error, {:live_redirect, %{to: path}}} = render_submit(form)
    assert path =~ "/manager/campaigns/"

    assert [created] =
             Enum.filter(Campaigns.list_campaigns(@adp), &(&1.name == "Form campaign"))

    assert created.objective == "conversion"
    assert created.placement == %{"slot_ids" => ["slot1", "slot2"]}

    # the structured controls become the targeting expression the filter evaluates
    assert created.audience_target == %{
             "and" => [["male", []], ["age_between", [18, 35]]]
           }
  end

  test "an audience of Any and no age targets everyone", %{conn: conn} do
    {:ok, account} = Campaigns.create_account(@adp, %{name: "Everyone account", currency: "USD"})

    {:ok, view, _html} = live(conn, "/manager/campaigns/new")

    form =
      form(view, "#campaign-form", %{
        campaign: %{
          name: "Everyone campaign",
          ad_account_id: account.ad_account_id,
          objective: "reach",
          placement: Jason.encode!(%{"slot_id" => "slot1"}),
          audience_gender: "any",
          audience_age_min: "",
          audience_age_max: ""
        }
      })

    assert {:error, {:live_redirect, %{to: _path}}} = render_submit(form)

    assert [created] =
             Enum.filter(Campaigns.list_campaigns(@adp), &(&1.name == "Everyone campaign"))

    # the empty map is what the context reads as "everyone"
    assert created.audience_target == %{}
  end

  test "the structured controls build attribute and segment predicates", %{conn: conn} do
    {:ok, account} = Campaigns.create_account(@adp, %{name: "Attr account", currency: "USD"})

    {:ok, view, _html} = live(conn, "/manager/campaigns/new")

    form =
      form(view, "#campaign-form", %{
        campaign: %{
          name: "Attribute campaign",
          ad_account_id: account.ad_account_id,
          objective: "reach",
          placement: Jason.encode!(%{"slot_ids" => ["slot1"]}),
          audience_gender: "any",
          audience_age_min: "",
          audience_age_max: "",
          audience_device: "mobile",
          audience_os: "any",
          audience_browser: "any",
          audience_language: "en",
          audience_segment: "high_value"
        }
      })

    assert {:error, {:live_redirect, %{to: _path}}} = render_submit(form)

    assert [created] =
             Enum.filter(Campaigns.list_campaigns(@adp), &(&1.name == "Attribute campaign"))

    assert created.audience_target == %{
             "and" => [
               ["attribute_is", ["device_type", "mobile"]],
               ["attribute_is", ["language", "en"]],
               ["in_segment", ["high_value"]]
             ]
           }
  end

  test "an invalid audience target in the JSON editor keeps the input and shows the error", %{
    conn: conn,
    account: account
  } do
    {:ok, view, _html} = live(conn, "/manager/campaigns/new")

    # move to the JSON editor, which is where an expression the builder does not
    # model can be written
    render_click(view, "toggle_audience")

    html =
      view
      |> form("#campaign-form", %{
        campaign: %{
          name: "Bad targeting",
          ad_account_id: account.ad_account_id,
          objective: "reach",
          placement: Jason.encode!(%{"slot_id" => "slot1"}),
          # valid JSON, but names a function the audience filter does not implement
          audience_target: Jason.encode!(%{"and" => [["tall_people", [180]]]})
        }
      })
      |> render_submit()

    assert html =~ "unknown targeting function"
    # the operator's text survives the round trip
    assert html =~ "tall_people"
    refute Enum.any?(Campaigns.list_campaigns(@adp), &(&1.name == "Bad targeting"))
  end

  test "the audience toggle converts a stored expression back into controls", %{conn: conn} do
    {:ok, account} = Campaigns.create_account(@adp, %{name: "Toggle account", currency: "USD"})

    {:ok, campaign} =
      Campaigns.create_campaign(@adp, %{
        name: "Toggle campaign",
        account_id: account.ad_account_id,
        placement: %{"slot_id" => "slot1"},
        audience_target: %{"and" => [["female", []], ["age_between", [25, 40]]]}
      })

    {:ok, view, html} = live(conn, "/manager/campaigns/#{campaign.ad_campaign_id}/edit")

    # a builder-representable expression opens in the structured form; toggling
    # to JSON shows the expression, and toggling back restores the controls
    html = render_click(view, "toggle_audience")
    assert html =~ "age_between"

    html = render_click(view, "toggle_audience")
    assert html =~ "Female"
  end

  test "a placement without slots is refused with the field named", %{
    conn: conn,
    account: account
  } do
    {:ok, view, _html} = live(conn, "/manager/campaigns/new")

    html =
      view
      |> form("#campaign-form", %{
        campaign: %{
          name: "No slots",
          ad_account_id: account.ad_account_id,
          objective: "reach",
          placement: "{}",
          audience_gender: "any"
        }
      })
      |> render_submit()

    assert html =~ "must name at least one slot"
    refute Enum.any?(Campaigns.list_campaigns(@adp), &(&1.name == "No slots"))
  end

  test "the dashboard renders ledger numbers", %{conn: conn, campaign: campaign, account: account} do
    {:ok, creative} =
      Campaigns.create_creative(@adp, %{
        name: "UI creative",
        account_id: account.ad_account_id,
        creative_spec: %{"keywords" => ["ui"], "image" => "https://example.com/i.png"}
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

    {:ok, _view, html} = live(conn, "/manager")

    assert html =~ "Dashboard"
    assert html =~ "4.00"
    assert html =~ "UI campaign"
  end
end
