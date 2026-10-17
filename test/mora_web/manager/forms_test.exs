defmodule MoraWeb.Manager.FormsTest do
  @moduledoc """
  The M4 form slice: ad create/edit, creative create/edit, account edit, and the
  dashboard window picker.

  These drive the real context and the real login. The only stub is the OpenSearch
  projection the context writes through (the `:ads_indexer` seam, no-op in tests).

  The ad-form tests matter most: an ad is where the money decisions are made, so
  the fixed-bid and paced-bid shapes must land in the context in the form the
  planner can price. A bid that projects into no bid is refused at the keyboard,
  not discovered as an ad that silently never serves.
  """

  use MoraWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Mora.Campaigns
  alias Mora.Repo
  alias Mora.Repo.AdPublisher

  @adp "adp_forms_test"

  setup do
    {:ok, _} =
      %AdPublisher{}
      |> AdPublisher.changeset(%{adp_id: @adp, name: @adp, enabled: true})
      |> Repo.insert()

    {:ok, account} = Campaigns.create_account(@adp, %{name: "Forms account", currency: "USD"})

    {:ok, campaign} =
      Campaigns.create_campaign(@adp, %{
        name: "Forms campaign",
        account_id: account.ad_account_id,
        placement: %{"slot_ids" => ["slot1"]}
      })

    {:ok, creative} =
      Campaigns.create_creative(@adp, %{
        name: "Forms creative",
        account_id: account.ad_account_id,
        creative_spec: %{"keywords" => ["forms"], "image" => "https://example.com/i.png"}
      })

    conn = log_in(build_conn())
    {:ok, conn: conn, account: account, campaign: campaign, creative: creative}
  end

  defp log_in(conn) do
    conn
    |> post("/manager/login", %{adp_id: @adp, password: "test-password"})
    |> recycle()
  end

  # --- ad forms ----------------------------------------------------------------

  test "an ad can be created with a fixed bid from the form", %{
    conn: conn,
    campaign: campaign,
    creative: creative
  } do
    {:ok, view, _html} = live(conn, "/manager/campaigns/#{campaign.ad_campaign_id}/ads/new")

    form =
      form(view, "#ad-form", %{
        ad: %{
          creative_id: creative.ad_creative_id,
          cost_model: "cpm",
          bid: "2.5",
          url: "https://example.com/landing",
          from: "2026-01-01T00:00",
          to: "2026-12-31T23:59"
        }
      })

    assert {:error, {:live_redirect, %{to: path}}} = render_submit(form)
    assert path =~ "/manager/campaigns/#{campaign.ad_campaign_id}"

    [ad] = Campaigns.list_ads(@adp, %{campaign_id: campaign.ad_campaign_id})
    assert ad.budget == %{"bid" => 2.5}
    assert ad.cost_model == :cpm
    assert ad.landing_spec == %{"url" => "https://example.com/landing"}
    # datetime-local gains seconds and a UTC zone on the way in
    assert ad.schedule == %{"from" => "2026-01-01T00:00:00Z", "to" => "2026-12-31T23:59:00Z"}
  end

  test "an ad can be created with a paced bid and window", %{
    conn: conn,
    campaign: campaign,
    creative: creative
  } do
    {:ok, view, _html} = live(conn, "/manager/campaigns/#{campaign.ad_campaign_id}/ads/new")

    form =
      form(view, "#ad-form", %{
        ad: %{
          creative_id: creative.ad_creative_id,
          cost_model: "cpa",
          # no fixed bid: a paced amount with a window
          amount: "500",
          start_at: "2026-01-01T00:00",
          end_at: "2026-06-30T00:00",
          url: "https://example.com/landing",
          from: "2026-01-01T00:00",
          to: "2026-06-30T00:00"
        }
      })

    assert {:error, {:live_redirect, %{to: _path}}} = render_submit(form)

    [ad] = Campaigns.list_ads(@adp, %{campaign_id: campaign.ad_campaign_id})
    assert ad.budget["amount"] == 500.0
    assert ad.budget["start_at"] == "2026-01-01T00:00:00Z"
    assert is_nil(ad.budget["bid"])
  end

  test "an ad with no bid at all is refused with the field named", %{
    conn: conn,
    campaign: campaign,
    creative: creative
  } do
    {:ok, view, _html} = live(conn, "/manager/campaigns/#{campaign.ad_campaign_id}/ads/new")

    html =
      view
      |> form("#ad-form", %{
        ad: %{
          creative_id: creative.ad_creative_id,
          cost_model: "cpm",
          # no bid, no paced amount
          bid: "",
          amount: "",
          url: "https://example.com/landing",
          from: "2026-01-01T00:00",
          to: "2026-12-31T23:59"
        }
      })
      |> render_submit()

    assert html =~ "must be a fixed bid"
    assert Campaigns.list_ads(@adp, %{campaign_id: campaign.ad_campaign_id}) == []
  end

  test "an ad with a backwards flight window is refused", %{
    conn: conn,
    campaign: campaign,
    creative: creative
  } do
    {:ok, view, _html} = live(conn, "/manager/campaigns/#{campaign.ad_campaign_id}/ads/new")

    html =
      view
      |> form("#ad-form", %{
        ad: %{
          creative_id: creative.ad_creative_id,
          cost_model: "cpm",
          bid: "1.0",
          url: "https://example.com",
          from: "2026-12-31T23:59",
          to: "2026-01-01T00:00"
        }
      })
      |> render_submit()

    # the message's "<" is HTML-escaped in the render; assert on the unescaped part
    assert html =~ "ISO8601"
    assert Campaigns.list_ads(@adp, %{campaign_id: campaign.ad_campaign_id}) == []
  end

  test "an existing ad can be edited", %{conn: conn, campaign: campaign, creative: creative} do
    {:ok, ad} =
      Campaigns.create_ad(@adp, %{
        campaign_id: campaign.ad_campaign_id,
        creative_id: creative.ad_creative_id,
        cost_model: "cpm",
        landing_spec: %{"url" => "https://example.com/old"},
        budget: %{"bid" => 1.0},
        schedule: %{"from" => "2026-01-01T00:00:00Z", "to" => "2026-12-31T00:00:00Z"}
      })

    {:ok, view, _html} = live(conn, "/manager/ads/#{ad.ad_ad_id}/edit")

    form =
      form(view, "#ad-form", %{
        ad: %{
          creative_id: creative.ad_creative_id,
          cost_model: "cpc",
          bid: "3.0",
          url: "https://example.com/new",
          from: "2026-01-01T00:00",
          to: "2026-12-31T23:59"
        }
      })

    assert {:error, {:live_redirect, %{to: _path}}} = render_submit(form)

    updated = Campaigns.get_ad(@adp, ad.ad_ad_id)
    assert updated.budget == %{"bid" => 3.0}
    assert updated.cost_model == :cpc
    assert updated.landing_spec == %{"url" => "https://example.com/new"}
  end

  # --- creative forms ---------------------------------------------------------

  test "a creative can be created with structured spec fields", %{conn: conn, account: account} do
    {:ok, view, _html} = live(conn, "/manager/creatives/new")

    # the native format renders the headline/body fields; the image format does not
    view
    |> form("#creative-form")
    |> render_change(%{creative: %{format: "native"}})

    form =
      form(view, "#creative-form", %{
        creative: %{
          name: "Structured creative",
          ad_account_id: account.ad_account_id,
          format: "native",
          image: "https://example.com/i.png",
          headline: "Headline",
          body: "Body text",
          keywords: "iphone, smartphone",
          categories: "electronics"
        }
      })

    assert {:error, {:live_redirect, %{to: "/manager/creatives"}}} = render_submit(form)

    [creative] =
      Enum.filter(Campaigns.list_creatives(@adp), &(&1.name == "Structured creative"))

    assert creative.format == :native
    assert creative.creative_spec["image"] == "https://example.com/i.png"
    assert creative.creative_spec["headline"] == "Headline"
    assert creative.creative_spec["body"] == "Body text"
    # comma lists become arrays
    assert creative.creative_spec["keywords"] == ["iphone", "smartphone"]
    assert creative.creative_spec["categories"] == ["electronics"]
  end

  test "editing a creative preserves spec keys the form does not model", %{
    conn: conn,
    account: account
  } do
    {:ok, creative} =
      Campaigns.create_creative(@adp, %{
        name: "Rich creative",
        account_id: account.ad_account_id,
        format: :native,
        # a key the form has no field for
        creative_spec: %{
          "headline" => "Old",
          "body" => "Body",
          "image" => "https://example.com/i.png",
          "custom_field" => "keep me"
        }
      })

    {:ok, view, _html} = live(conn, "/manager/creatives/#{creative.ad_creative_id}/edit")

    form =
      form(view, "#creative-form", %{
        creative: %{
          name: "Rich creative renamed",
          format: "native",
          headline: "New",
          body: "Body",
          image: "",
          keywords: "",
          categories: ""
        }
      })

    assert {:error, {:live_redirect, %{to: "/manager/creatives"}}} = render_submit(form)

    updated = Campaigns.get_creative(@adp, creative.ad_creative_id)
    assert updated.name == "Rich creative renamed"
    assert updated.creative_spec["headline"] == "New"
    # the unknown key survives a round trip through the structured form
    assert updated.creative_spec["custom_field"] == "keep me"
  end

  # --- account edit -----------------------------------------------------------

  test "an account can be edited", %{conn: conn} do
    {:ok, account} = Campaigns.create_account(@adp, %{name: "Editable", currency: "USD"})

    {:ok, view, _html} = live(conn, "/manager/accounts/#{account.ad_account_id}/edit")

    form =
      form(view, "#account-edit-form", %{
        account: %{name: "Edited", currency: "EUR", timezone: "UTC"}
      })

    assert {:error, {:live_redirect, %{to: "/manager/accounts"}}} = render_submit(form)

    updated = Campaigns.get_account(@adp, account.ad_account_id)
    assert updated.name == "Edited"
    assert updated.currency == "EUR"
    assert updated.timezone == "UTC"
  end

  # --- dashboard window picker --------------------------------------------------

  test "the dashboard window picker narrows the reported window", %{conn: conn} do
    {:ok, view, html} = live(conn, "/manager")
    assert html =~ "last 7 days"

    # patching to 30 days re-loads the window; the subtitle reflects it
    html = render_patch(view, "/manager?days=30")
    assert html =~ "last 30 days"

    # an out-of-range value falls back to the default rather than scanning
    html = render_patch(view, "/manager?days=9999")
    assert html =~ "last 7 days"
  end
end
