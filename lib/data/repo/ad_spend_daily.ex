defmodule Mora.Repo.AdSpendDaily do
  use Ecto.Schema

  import Ecto.Changeset

  schema "ad_spend_daily" do
    field :ad_ad_id, :string
    field :ad_campaign_id, :string
    field :adp_id, :string
    field :day, :date
    field :amount_micros, :integer
    field :currency, :string, default: "USD"

    timestamps()
  end

  def changeset(entry, attrs) do
    entry
    |> cast(attrs, [:ad_ad_id, :ad_campaign_id, :adp_id, :day, :amount_micros, :currency])
    |> validate_required([:ad_ad_id, :adp_id, :day])
  end
end
