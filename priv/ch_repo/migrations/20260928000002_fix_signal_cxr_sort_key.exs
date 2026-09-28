defmodule Mora.Repo.Migrations.FixSignalCxrSortKey do
  use Ecto.Migration

  @moduledoc """
  Gives the event table a usable sort key.

  It was created with `order_by: tuple()`, an empty sort key, so every query was a
  full table scan — and CTR/CVR aggregation over the whole table is the hottest read
  the event path does. The table is now partitioned by month and sorted by the
  columns the feedback query actually filters and groups by.

  The table is recreated rather than altered because it holds only recent analytics
  events. A production deployment of this change would re-create the table in the
  pixel service, where the events live, and would be a deliberate migration.
  """

  def up do
    # ecto_ch has no drop_if_exists/1 for tables
    execute("DROP TABLE IF EXISTS signal_cxr")

    execute("""
    CREATE TABLE signal_cxr (
      id String,
      adp_id String,
      source_id String,
      target_id String,
      type Int32,
      timestamp DateTime64(3),
      user_id String,
      session_id String,
      context Map(String, String)
    )
    ENGINE = MergeTree
    PARTITION BY toYYYYMM(timestamp)
    ORDER BY (adp_id, type, timestamp)
    """)
  end

  def down do
    execute("DROP TABLE IF EXISTS signal_cxr")
  end
end
