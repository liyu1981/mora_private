defmodule Mora.Repo.Migrations.CreateAdSpendDailyRollup do
  use Ecto.Migration

  @moduledoc """
  A daily rollup of the spend ledger.

  `Mora.Measurement.Ad.query_spent/3` sums the ledger over a campaign's flight, and
  `Mora.Budget.spent_between/3` sums it over an arbitrary window. The ledger is
  append-only and never truncated, so both queries get slower forever — and one of them
  runs on the hot path of every paced bid.

  The rollup is a cache, not the record: the ledger stays authoritative and the two are
  reconciled from it. The table is bounded by (ad, day) rather than growing with traffic.
  """

  def change do
    create table(:ad_spend_daily, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :ad_ad_id, :string, null: false
      add :ad_campaign_id, :string
      add :adp_id, :string, null: false
      add :day, :date, null: false
      add :amount_micros, :bigint, null: false, default: 0
      add :currency, :string, null: false, default: "USD"

      timestamps()
    end

    create unique_index(:ad_spend_daily, [:ad_ad_id, :day])
    create index(:ad_spend_daily, [:adp_id, :day])
  end
end
