defmodule Mora.Repo.AdSpendReservation do
  use Ecto.Schema

  import Ecto.Changeset

  schema "ad_spend_reservation" do
    field :ad_ad_id, :string
    field :ad_campaign_id, :string
    field :adp_id, :string
    field :slot_id, :string
    field :request_id, :string
    field :track_id, :string
    field :amount_micros, :integer
    field :status, Mora.Fields.Enums.ReservationStatus, default: :reserved
    field :day, :date
    field :expires_at, :utc_datetime_usec

    timestamps()
  end

  def changeset(reservation, attrs) do
    reservation
    |> cast(attrs, [
      :ad_ad_id,
      :ad_campaign_id,
      :adp_id,
      :slot_id,
      :request_id,
      :track_id,
      :amount_micros,
      :status,
      :day,
      :expires_at
    ])
    |> validate_required([:ad_ad_id, :adp_id, :request_id, :amount_micros, :day, :expires_at])
  end
end
