defmodule Mora.Repo.Migrations.AddSignalCxrRetention do
  use Ecto.Migration

  @moduledoc """
  Bounds the growth of the analytics event table.

  `signal_cxr` had no TTL, so it grew without limit while serving a purpose it is not
  good at: it is an *analytics copy*, and the authoritative spend record is the Postgres
  ledger. An ad server that never forgets its tracking events will eventually fill the
  disk and take the ClickHouse outage that Phase 3 was designed to survive.

  Retention is deliberately generous. `Mora.Signal.Feedback` derives CTR and CVR from
  this table, so the window has to be long enough that a campaign's whole flight is
  still represented when its pacing is being read.
  """

  @retention_days 180

  def up do
    execute("""
    ALTER TABLE signal_cxr
      MODIFY TTL toDateTime(timestamp) + INTERVAL #{@retention_days} DAY
    """)
  end

  def down do
    execute("ALTER TABLE signal_cxr REMOVE TTL")
  end
end
