defmodule Mora.Repo.AdHierarchyTest do
  @moduledoc """
  Traverses the ad hierarchy through Ecto associations.

  `Mora.Repo.AdCampaign` and `Mora.Repo.AdCreative` pointed their `belongs_to` at
  modules that do not exist (`Mora.AdPublisher` / `Mora.AdAccount`), so the hierarchy
  could not be loaded at all. Nothing exercised these associations, which is why it
  went unnoticed.
  """

  use Mora.DataCase

  alias Mora.Repo.AdAccount
  alias Mora.Repo.AdAd
  alias Mora.Repo.AdCampaign
  alias Mora.Repo.AdCreative
  alias Mora.Repo.AdPublisher

  @adp_id "adp_hier"

  defp put(schema, pk_field, pk_value, attrs) do
    attrs = Map.put(attrs, pk_field, pk_value)

    case Repo.get(schema, pk_value) do
      nil -> Repo.insert!(Ecto.Changeset.change(struct(schema, %{}), attrs))
      row -> row |> Ecto.Changeset.change(attrs) |> Repo.update!()
    end
  end

  setup do
    put(AdPublisher, :adp_id, @adp_id, %{name: "P", enabled: true})

    put(AdAccount, :ad_account_id, "acct", %{
      adp_id: @adp_id,
      name: "A",
      status: 0,
      currency: "USD",
      timezone: "UTC"
    })

    put(AdCampaign, :ad_campaign_id, "camp", %{
      adp_id: @adp_id,
      ad_account_id: "acct",
      name: "C",
      objective: "reach",
      status: 0,
      placement: %{"slot_id" => "slot1"},
      audience_target: %{}
    })

    put(AdCreative, :ad_creative_id, "cre", %{
      adp_id: @adp_id,
      ad_account_id: "acct",
      name: "CR",
      status: 0,
      creative_spec: %{"image" => "https://example.com/i.png"}
    })

    ad =
      put(AdAd, :ad_ad_id, "ad", %{
        adp_id: @adp_id,
        cid: "camp",
        creative_id: "cre",
        status: 0,
        cost_model: :cpm,
        landing_spec: %{},
        budget: %{"bid" => 1.0},
        schedule: %{}
      })

    %{ad: ad}
  end

  test "an ad loads its campaign, account and publisher", %{ad: ad} do
    loaded = Repo.preload(ad, campaign: [ad_account: :publisher])

    assert loaded.campaign.ad_campaign_id == "camp"
    assert loaded.campaign.ad_account.ad_account_id == "acct"
    assert loaded.campaign.ad_account.publisher.adp_id == @adp_id
  end

  test "an ad loads its creative and publisher", %{ad: ad} do
    loaded = Repo.preload(ad, [:creative, :publisher])

    assert loaded.creative.ad_creative_id == "cre"
    assert loaded.publisher.adp_id == @adp_id
  end

  test "a campaign loads its publisher and account" do
    campaign = Repo.get!(AdCampaign, "camp") |> Repo.preload([:publisher, :ad_account])

    assert campaign.publisher.adp_id == @adp_id
    assert campaign.ad_account.ad_account_id == "acct"
  end

  test "a creative loads its publisher and account" do
    creative = Repo.get!(AdCreative, "cre") |> Repo.preload([:publisher, :ad_account])

    assert creative.publisher.adp_id == @adp_id
    assert creative.ad_account.ad_account_id == "acct"
  end
end
