defmodule Mora.Repo.AdSpendLedger do
  use Ecto.Schema

  import Ecto.Changeset

  @derive {Inspect, except: [:__meta__]}
  schema "ad_spend_ledger" do
    field :ad_ad_id, :string
    field :ad_campaign_id, :string
    field :adp_id, :string
    field :slot_id, :string
    field :request_id, :string
    field :track_id, :string
    field :reservation_id, :integer
    field :source_id, :string
    field :event_id, :string
    field :amount_micros, :integer
    field :currency, :string, default: "USD"
    field :kind, Mora.Fields.Enums.SpendKind
    field :occurred_at, :utc_datetime_usec

    timestamps()
  end

  def changeset(entry, attrs) do
    entry
    |> cast(attrs, [
      :ad_ad_id,
      :ad_campaign_id,
      :adp_id,
      :slot_id,
      :request_id,
      :track_id,
      :reservation_id,
      :source_id,
      :event_id,
      :amount_micros,
      :currency,
      :kind,
      :occurred_at
    ])
    |> validate_required([:ad_ad_id, :adp_id, :amount_micros, :kind, :occurred_at])
  end
end
