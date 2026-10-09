defmodule Mora.Repo.AdCampaign do
  use Ecto.Schema

  import Ecto.Changeset

  alias Mora.Fields.Enums.ActiveStatus

  @primary_key {:ad_campaign_id, :string, []}
  schema "ad_campaign" do
    field :name, :string
    field :objective, :string
    field :status, Mora.Fields.Enums.ActiveStatus, default: :active
    field :placement, :map, default: %{}
    field :audience_target, :map, default: %{}

    belongs_to :publisher, Mora.Repo.AdPublisher,
      references: :adp_id,
      type: :string,
      foreign_key: :adp_id

    belongs_to :ad_account, Mora.Repo.AdAccount,
      references: :ad_account_id,
      type: :string,
      foreign_key: :ad_account_id

    # microsecond precision: the ads manager does optimistic concurrency on
    # updated_at, which second precision cannot distinguish within one write burst
    timestamps(type: :naive_datetime_usec)
  end

  def changeset(ad_campaign, attrs) do
    ad_campaign
    |> cast(attrs, [
      :ad_campaign_id,
      :adp_id,
      :ad_account_id,
      :name,
      :objective,
      :status,
      :placement,
      :audience_target
    ])
    |> validate_required([:ad_campaign_id, :adp_id, :ad_account_id])
    |> validate_inclusion(:status, ActiveStatus.values())
  end
end
