defmodule Mora.Repo.AdAd do
  use Ecto.Schema

  import Ecto.Changeset

  alias Mora.Fields.Enums.ActiveStatus
  alias Mora.Fields.Enums.AdCostModel

  @primary_key {:ad_ad_id, :string, []}
  schema "ad_ad" do
    field :status, Mora.Fields.Enums.ActiveStatus, default: :active
    field :landing_spec, :map, default: %{}
    field :budget, :map, default: %{}
    field :cost_model, Mora.Fields.Enums.AdCostModel, default: :ocpm
    field :schedule, :map, default: %{}

    belongs_to :campaign, Mora.Repo.AdCampaign,
      references: :ad_campaign_id,
      type: :string,
      foreign_key: :cid

    belongs_to :publisher, Mora.Repo.AdPublisher,
      references: :adp_id,
      type: :string,
      foreign_key: :adp_id

    belongs_to :creative, Mora.Repo.AdCreative,
      references: :ad_creative_id,
      type: :string,
      foreign_key: :creative_id

    # microsecond precision: the ads manager does optimistic concurrency on
    # updated_at, which second precision cannot distinguish within one write burst
    timestamps(type: :naive_datetime_usec)
  end

  def changeset(ad_ad, attrs) do
    ad_ad
    |> cast(attrs, [
      :ad_ad_id,
      :cid,
      :adp_id,
      :status,
      :landing_spec,
      :budget,
      :cost_model,
      :schedule,
      :creative_id
    ])
    |> validate_required([:ad_ad_id, :cid, :adp_id])
    |> validate_inclusion(:status, ActiveStatus.values())
    |> validate_inclusion(:cost_model, AdCostModel.values())
  end
end
