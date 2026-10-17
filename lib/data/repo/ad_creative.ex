defmodule Mora.Repo.AdCreative do
  use Ecto.Schema

  import Ecto.Changeset

  alias Mora.Fields.Enums.ActiveStatus
  alias Mora.Fields.Enums.CreativeFormat

  @primary_key {:ad_creative_id, :string, []}
  schema "ad_creative" do
    field :name, :string
    field :status, Mora.Fields.Enums.ActiveStatus, default: :active
    field :format, CreativeFormat, default: :image
    field :creative_spec, :map, default: %{}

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

  def changeset(ad_creative, attrs) do
    ad_creative
    |> cast(attrs, [
      :ad_creative_id,
      :adp_id,
      :ad_account_id,
      :name,
      :status,
      :format,
      :creative_spec
    ])
    |> validate_required([:ad_creative_id, :adp_id, :ad_account_id])
    |> validate_inclusion(:status, ActiveStatus.values())
    |> validate_inclusion(:format, CreativeFormat.values())
  end
end
