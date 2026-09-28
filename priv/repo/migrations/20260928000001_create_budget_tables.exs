defmodule Mora.Repo.Migrations.CreateBudgetTables do
  use Ecto.Migration

  @moduledoc """
  Authoritative budget and spend accounting for Mora.

  Postgres holds the ledger, not ClickHouse: budget enforcement needs strongly
  consistent reads and writes, and a MergeTree table is eventually consistent.

  Money is stored in integer micros (1/1_000_000 of the currency unit) so repeated
  addition of fractional CPM/CPC/CPA amounts cannot drift. The auction works in
  floats; conversion happens at this boundary.

  The `ad_spend_ledger` is append-only. The running totals in
  `ad_spend_daily_cap` are a cache of it, kept current in the same transaction as the
  write, so the hot path never has to sum the ledger to decide whether an ad may bid.
  """

  def change do
    create table(:ad_budget_daily_cap, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :ad_ad_id, :string, null: false
      add :ad_campaign_id, :string
      add :adp_id, :string, null: false
      add :day, :date, null: false
      add :cap_micros, :bigint, null: false, default: 0
      add :spent_micros, :bigint, null: false, default: 0
      # budget held by reservations that have not been committed to spend yet
      add :reserved_micros, :bigint, null: false, default: 0
      add :currency, :string, null: false, default: "USD"

      timestamps()
    end

    create unique_index(:ad_budget_daily_cap, [:ad_ad_id, :day])

    create table(:ad_spend_reservation, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :ad_ad_id, :string, null: false
      add :ad_campaign_id, :string
      add :adp_id, :string, null: false
      add :slot_id, :string
      add :request_id, :string, null: false
      add :track_id, :string
      add :amount_micros, :bigint, null: false
      add :status, :integer, null: false, default: 0
      # which budget day the hold is against, so committing an impression after
      # midnight moves the right cap row rather than today's
      add :day, :date, null: false
      add :expires_at, :utc_datetime_usec, null: false

      timestamps()
    end

    # one reservation per (request, ad): a retried request cannot reserve twice
    create unique_index(:ad_spend_reservation, [:request_id, :ad_ad_id])

    # the sweeper scans for expired reservations
    create index(:ad_spend_reservation, [:status, :expires_at])
    create table(:ad_spend_ledger, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :ad_ad_id, :string, null: false
      add :ad_campaign_id, :string
      add :adp_id, :string, null: false
      add :slot_id, :string
      add :request_id, :string
      add :track_id, :string
      add :reservation_id, :bigint
      add :source_id, :string
      add :amount_micros, :bigint, null: false
      add :currency, :string, null: false, default: "USD"
      add :kind, :integer, null: false
      add :occurred_at, :utc_datetime_usec, null: false

      timestamps()
    end

    # the read paths that matter: "what has this ad spent today", and "what has this
    # campaign spent over this window"
    create index(:ad_spend_ledger, [:ad_ad_id, :occurred_at])
    create index(:ad_spend_ledger, [:ad_campaign_id, :occurred_at])
    create index(:ad_spend_ledger, [:adp_id, :occurred_at])
  end
end
