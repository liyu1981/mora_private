defmodule Mora.CampaignsTest do
  @moduledoc """
  The ads-manager write path: CRUD, write-time validation, the status state
  machine, tenancy, and the write-through re-projection contract.

  The re-projection tests are the important ones. A pause that does not reach the
  OpenSearch document is not a pause — the auction would keep serving — so these
  pin both directions of the failure: the *right* ads get re-projected, and a
  projection failure rolls the write back rather than leaving Postgres and the
  index disagreeing.
  """

  use Mora.DataCase, async: true

  alias Mora.Campaigns
  alias Mora.Repo
  alias Mora.Repo.AdPublisher
  alias Mora.TestIndexer

  @adp "adp_campaigns_test"
  @other_adp "adp_campaigns_other"

  setup do
    TestIndexer.mode(:record)
    on_exit(fn -> TestIndexer.mode(:noop) end)

    # accounts hang off a publisher, so the tenant has to exist as one
    for adp <- [@adp, @other_adp] do
      {:ok, _} =
        %AdPublisher{}
        |> AdPublisher.changeset(%{adp_id: adp, name: adp, enabled: true})
        |> Repo.insert()
    end

    {:ok, account} = Campaigns.create_account(@adp, %{name: "Test Account", currency: "USD"})
    {:ok, campaign} = Campaigns.create_campaign(@adp, campaign_attrs(account.ad_account_id))
    {:ok, creative} = Campaigns.create_creative(@adp, creative_attrs(account.ad_account_id))

    {:ok, account: account, campaign: campaign, creative: creative}
  end

  defp campaign_attrs(account_id, overrides \\ %{}) do
    Map.merge(
      %{
        name: "iPhone reach",
        account_id: account_id,
        objective: "reach",
        placement: %{"slot_ids" => ["slot1", "slot2"]},
        audience_target: %{}
      },
      overrides
    )
  end

  defp creative_attrs(account_id, overrides \\ %{}) do
    Map.merge(
      %{
        name: "iPhone banner",
        account_id: account_id,
        creative_spec: %{
          "image" => "https://example.com/i.png",
          "headline" => "The latest iPhone",
          "keywords" => ["iphone"],
          "categories" => ["electronics"]
        }
      },
      overrides
    )
  end

  defp ad_attrs(campaign, creative, overrides \\ %{}) do
    Map.merge(
      %{
        campaign_id: campaign.ad_campaign_id,
        creative_id: creative.ad_creative_id,
        cost_model: "cpm",
        landing_spec: %{"url" => "https://example.com/iphone"},
        budget: %{"bid" => 2.5},
        schedule: %{"from" => "2026-01-01T00:00:00Z", "to" => "2026-12-31T23:59:59Z"}
      },
      overrides
    )
  end

  # --- accounts -----------------------------------------------------------------

  test "account CRUD, scoped to the tenant", %{account: account} do
    assert Campaigns.list_accounts(@adp) |> Enum.map(& &1.ad_account_id) == [
             account.ad_account_id
           ]

    assert {:ok, updated} =
             Campaigns.update_account(@adp, account.ad_account_id, %{name: "Renamed"})

    assert updated.name == "Renamed"

    # another tenant sees nothing
    assert Campaigns.list_accounts(@other_adp) == []
    assert Campaigns.get_account(@other_adp, account.ad_account_id) == nil
  end

  test "account requires a name and a valid currency" do
    assert {:error, changeset} = Campaigns.create_account(@adp, %{currency: "USD"})
    assert errors_on(changeset).name

    assert {:error, changeset} = Campaigns.create_account(@adp, %{name: "x", currency: "DOLLARS"})
    assert errors_on(changeset).currency
  end

  # --- campaigns ----------------------------------------------------------------

  test "campaign create validates placement, objective and targeting", %{account: account} do
    # a campaign that names no slot can never be recalled
    assert {:error, changeset} =
             Campaigns.create_campaign(
               @adp,
               campaign_attrs(account.ad_account_id, %{placement: %{}})
             )

    assert errors_on(changeset).placement

    assert {:error, changeset} =
             Campaigns.create_campaign(
               @adp,
               campaign_attrs(account.ad_account_id, %{objective: "profit"})
             )

    assert errors_on(changeset).objective

    # an unknown targeting function would raise (or drop the ad) at serve time
    assert {:error, changeset} =
             Campaigns.create_campaign(@adp, %{
               account_id: account.ad_account_id,
               name: "bad targeting",
               placement: %{"slot_id" => "slot1"},
               audience_target: %{"and" => [["tall_people", [180]]]}
             })

    assert errors_on(changeset).audience_target
  end

  test "audience targeting accepts known attributes and segments, rejects unknown ones", %{
    account: account
  } do
    for target <- [
          %{"and" => [["attribute_is", ["device_type", "mobile"]]]},
          %{"and" => [["attribute_in", ["os", ["ios", "android"]]]]},
          %{"and" => [["location_within", ["US-CA"]]]},
          %{"and" => [["in_segment", ["high_value"]]]}
        ] do
      assert {:ok, _} =
               Campaigns.create_campaign(
                 @adp,
                 campaign_attrs(account.ad_account_id, %{audience_target: target})
               )
    end

    # a generic predicate naming a non-targetable attribute is refused at write time
    assert {:error, changeset} =
             Campaigns.create_campaign(
               @adp,
               campaign_attrs(account.ad_account_id, %{
                 audience_target: %{"and" => [["attribute_is", ["shoe_size", "42"]]]}
               })
             )

    assert errors_on(changeset).audience_target
  end

  test "a campaign cannot be created under another tenant's account" do
    {:ok, other_account} = Campaigns.create_account(@other_adp, %{name: "Other"})

    assert {:error, {:unknown_account, _}} =
             Campaigns.create_campaign(@adp, campaign_attrs(other_account.ad_account_id))
  end

  test "campaign update re-projects every ad of the campaign", %{campaign: campaign} do
    {:ok, creative} = Campaigns.create_creative(@adp, creative_attrs(campaign.ad_account_id))
    {:ok, ad1} = Campaigns.create_ad(@adp, ad_attrs(campaign, creative))
    {:ok, ad2} = Campaigns.create_ad(@adp, ad_attrs(campaign, creative))

    TestIndexer.reset()

    assert {:ok, _} =
             Campaigns.update_campaign(@adp, campaign.ad_campaign_id, %{name: "New name"})

    # one call, carrying both of the campaign's ads
    assert [{_adp, projected}] = TestIndexer.calls()
    assert Enum.sort(projected) == Enum.sort([ad1.ad_ad_id, ad2.ad_ad_id])
  end

  test "campaign status verbs follow the state machine and re-project its ads", %{
    campaign: campaign
  } do
    {:ok, creative} = Campaigns.create_creative(@adp, creative_attrs(campaign.ad_account_id))
    {:ok, ad} = Campaigns.create_ad(@adp, ad_attrs(campaign, creative))

    TestIndexer.reset()
    assert {:ok, paused} = Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :pause)
    assert paused.status == :inactive
    # both ads of the campaign (here one) get re-projected with the new status
    assert TestIndexer.last_projected_ids() == [ad.ad_ad_id]

    assert {:ok, resumed} = Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :resume)
    assert resumed.status == :active

    assert {:ok, archived} =
             Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :archive)

    assert archived.status == :archived

    # archived is terminal: no resume, no pause, and a PATCH cannot change status
    assert {:error, :invalid_transition} =
             Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :resume)

    assert {:ok, still_archived} =
             Campaigns.update_campaign(@adp, campaign.ad_campaign_id, %{name: "Renamed"})

    assert still_archived.status == :archived
  end

  test "a regular update cannot change status", %{campaign: campaign} do
    assert {:ok, updated} =
             Campaigns.update_campaign(@adp, campaign.ad_campaign_id, %{status: "inactive"})

    # the field was silently dropped, not applied
    assert updated.status == :active
  end

  test "a stale write is refused rather than silently overwriting", %{campaign: campaign} do
    current = Campaigns.get_campaign(@adp, campaign.ad_campaign_id)

    # a concurrent writer changes the row after the reader saw it
    {:ok, _} = Campaigns.update_campaign(@adp, campaign.ad_campaign_id, %{name: "Concurrent"})

    stale = %{
      name: "From behind",
      expected_updated_at: NaiveDateTime.to_iso8601(current.updated_at)
    }

    assert {:error, :stale} = Campaigns.update_campaign(@adp, campaign.ad_campaign_id, stale)

    # the fresh value survives
    assert Campaigns.get_campaign(@adp, campaign.ad_campaign_id).name == "Concurrent"
  end

  test "campaigns are invisible across tenants", %{campaign: campaign} do
    assert Campaigns.get_campaign(@other_adp, campaign.ad_campaign_id) == nil
    assert Campaigns.list_campaigns(@other_adp) == []

    assert {:error, :not_found} =
             Campaigns.update_campaign(@other_adp, campaign.ad_campaign_id, %{name: "x"})
  end

  # --- creatives ----------------------------------------------------------------

  test "creative spec keywords and categories must be string lists", %{account: account} do
    assert {:error, changeset} =
             Campaigns.create_creative(
               @adp,
               creative_attrs(account.ad_account_id, %{creative_spec: %{"keywords" => [1, 2]}})
             )

    assert errors_on(changeset).creative_spec
  end

  test "a creative stores its format and defaults to image", %{account: account} do
    assert {:ok, default} = Campaigns.create_creative(@adp, creative_attrs(account.ad_account_id))
    assert default.format == :image

    assert {:ok, native} =
             Campaigns.create_creative(
               @adp,
               creative_attrs(account.ad_account_id, %{
                 name: "Native card",
                 format: "native",
                 creative_spec: %{"headline" => "Hi", "body" => "There"}
               })
             )

    assert native.format == :native
  end

  test "a format's required spec keys are enforced at write time", %{account: account} do
    # a native creative without a body is refused, and the error names the field
    assert {:error, changeset} =
             Campaigns.create_creative(
               @adp,
               creative_attrs(account.ad_account_id, %{
                 format: "native",
                 creative_spec: %{"headline" => "Hi"}
               })
             )

    assert Enum.any?(errors_on(changeset).creative_spec, &(&1 =~ "body"))

    # an unknown format is refused rather than silently defaulted
    assert {:error, changeset} =
             Campaigns.create_creative(
               @adp,
               creative_attrs(account.ad_account_id, %{format: "banner"})
             )

    assert errors_on(changeset).format
  end

  test "updating a creative re-projects the ads that use it", %{
    campaign: campaign,
    creative: creative
  } do
    {:ok, ad} = Campaigns.create_ad(@adp, ad_attrs(campaign, creative))

    TestIndexer.reset()

    assert {:ok, _} =
             Campaigns.update_creative(@adp, creative.ad_creative_id, %{name: "New banner"})

    assert TestIndexer.last_projected_ids() == [ad.ad_ad_id]
  end

  # --- ads ----------------------------------------------------------------------

  test "ad create validates the flight window, landing url and bidding shape", %{
    campaign: campaign,
    creative: creative
  } do
    assert {:error, changeset} =
             Campaigns.create_ad(
               @adp,
               ad_attrs(campaign, creative, %{
                 schedule: %{"from" => "2026-12-31T00:00:00Z", "to" => "2026-01-01T00:00:00Z"}
               })
             )

    assert errors_on(changeset).schedule

    assert {:error, changeset} =
             Campaigns.create_ad(@adp, ad_attrs(campaign, creative, %{landing_spec: %{}}))

    assert errors_on(changeset).landing_spec

    # a budget that projects into no bid would mean an ad that never serves
    assert {:error, changeset} =
             Campaigns.create_ad(
               @adp,
               ad_attrs(campaign, creative, %{budget: %{"feelings" => "good"}})
             )

    assert errors_on(changeset).budget
  end

  test "an ocpm ad requires a conversion campaign and a fixed target-cost bid", %{
    campaign: campaign,
    creative: creative
  } do
    # the shared fixture campaign is `reach`
    assert {:error, {:validation, message}} =
             Campaigns.create_ad(
               @adp,
               ad_attrs(campaign, creative, %{cost_model: "ocpm", budget: %{"bid" => 20.0}})
             )

    assert message =~ "conversion"

    {:ok, conversion} =
      Campaigns.create_campaign(
        @adp,
        campaign_attrs(campaign.ad_account_id, %{objective: "conversion"})
      )

    assert {:ok, ad} =
             Campaigns.create_ad(
               @adp,
               ad_attrs(conversion, creative, %{cost_model: "ocpm", budget: %{"bid" => 20.0}})
             )

    assert ad.cost_model == :ocpm

    # a paced ocpm budget is refused: pacing's anchor is an observed impression
    # price, the wrong unit for a per-action target
    assert {:error, changeset} =
             Campaigns.create_ad(
               @adp,
               ad_attrs(conversion, creative, %{
                 cost_model: "ocpm",
                 budget: %{
                   "amount" => 500.0,
                   "start_at" => "2026-01-01T00:00:00Z",
                   "end_at" => "2026-12-31T00:00:00Z"
                 }
               })
             )

    assert errors_on(changeset).budget
  end

  test "an ad cannot reference another tenant's campaign or creative", %{
    campaign: campaign,
    creative: creative
  } do
    {:ok, other_account} = Campaigns.create_account(@other_adp, %{name: "Other account"})

    {:ok, other_campaign} =
      Campaigns.create_campaign(@other_adp, campaign_attrs(other_account.ad_account_id))

    assert {:error, {:unknown_campaign, _}} =
             Campaigns.create_ad(
               @adp,
               ad_attrs(campaign, creative, %{campaign_id: other_campaign.ad_campaign_id})
             )

    assert {:error, {:unknown_creative, _}} =
             Campaigns.create_ad(
               @adp,
               ad_attrs(campaign, creative, %{creative_id: "cre_from_hell"})
             )
  end

  test "ad pause/resume/archive verbs and their re-projection", %{
    campaign: campaign,
    creative: creative
  } do
    {:ok, ad} = Campaigns.create_ad(@adp, ad_attrs(campaign, creative))

    TestIndexer.reset()
    assert {:ok, paused} = Campaigns.set_ad_status(@adp, ad.ad_ad_id, :pause)
    assert paused.status == :inactive
    assert TestIndexer.last_projected_ids() == [ad.ad_ad_id]

    assert {:ok, _} = Campaigns.set_ad_status(@adp, ad.ad_ad_id, :resume)
    assert {:ok, _} = Campaigns.set_ad_status(@adp, ad.ad_ad_id, :archive)
    assert {:error, :invalid_transition} = Campaigns.set_ad_status(@adp, ad.ad_ad_id, :pause)
  end

  # --- the re-projection contract ----------------------------------------------

  test "a projection failure rolls the write back", %{campaign: campaign} do
    TestIndexer.mode(:fail)

    # the pause does not apply: neither Postgres nor (newly) the index knows it
    assert {:error, :index_failed} =
             Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :pause)

    assert Campaigns.get_campaign(@adp, campaign.ad_campaign_id).status == :active

    # ... and the write can be retried once the index is back
    TestIndexer.mode(:record)
    assert {:ok, _} = Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :pause)
    assert Campaigns.get_campaign(@adp, campaign.ad_campaign_id).status == :inactive
  end

  test "creating an ad projects it, so it is recallable the moment it exists", %{
    campaign: campaign,
    creative: creative
  } do
    TestIndexer.reset()
    {:ok, ad} = Campaigns.create_ad(@adp, ad_attrs(campaign, creative))

    assert TestIndexer.last_projected_ids() == [ad.ad_ad_id]
  end

  # --- budget -------------------------------------------------------------------

  test "budget read and write go through the ledger's own semantics", %{
    campaign: campaign,
    creative: creative
  } do
    {:ok, ad} = Campaigns.create_ad(@adp, ad_attrs(campaign, creative))

    # no cap row: not budget-controlled, and reported as such rather than as infinity
    assert {:ok, position} = Campaigns.ad_budget(@adp, ad.ad_ad_id)
    refute position.controlled?

    assert {:ok, position} = Campaigns.set_ad_budget(@adp, ad.ad_ad_id, %{cap_amount: 100.0})
    assert position.controlled?
    assert position.cap_micros == 100_000_000
    assert position.available_micros == 100_000_000

    # budget is tenant-scoped like everything else
    assert {:error, :not_found} = Campaigns.ad_budget(@other_adp, ad.ad_ad_id)
  end
end
