defmodule Mora.Repo.AdBudgetDailyCap do
  use Ecto.Schema

  import Ecto.Changeset

  schema "ad_budget_daily_cap" do
    field :ad_ad_id, :string
    field :ad_campaign_id, :string
    field :adp_id, :string
    field :day, :date
    # money in integer micros; see the migration for why
    field :cap_micros, :integer
    field :spent_micros, :integer
    # budget held by outstanding reservations, not yet spent
    field :reserved_micros, :integer
    field :currency, :string, default: "USD"

    timestamps()
  end

  @doc "Budget that may still be spent today."
  def available_micros(%__MODULE__{} = cap) do
    max(cap.cap_micros - cap.spent_micros - cap.reserved_micros, 0)
  end

  def changeset(cap, attrs) do
    cap
    |> cast(attrs, [
      :ad_ad_id,
      :ad_campaign_id,
      :adp_id,
      :day,
      :cap_micros,
      :spent_micros,
      :reserved_micros,
      :currency
    ])
    |> validate_required([:ad_ad_id, :adp_id, :day, :cap_micros])
  end
end
