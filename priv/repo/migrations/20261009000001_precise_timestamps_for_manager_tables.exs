defmodule Mora.Repo.Migrations.PreciseTimestampsForManagerTables do
  use Ecto.Migration

  @moduledoc """
  Microsecond precision for the campaign tables' timestamps.

  The ads manager does optimistic concurrency on `updated_at`: a client reads an
  entity, edits it, and sends the `updated_at` it saw; a mismatch is a 409 rather
  than a silent overwrite of a concurrent edit. At the default second precision two
  writes inside the same second produce identical timestamps, so the check cannot
  tell "unchanged" from "changed by someone else a moment ago" — which is exactly
  the double-submit case it exists to catch.

  `naive_datetime_usec` keeps the columns timezone-naive (they are UTC by
  convention, like everything else here) and makes the comparison meaningful.
  """

  @tables ~w(ad_account ad_campaign ad_creative ad_ad)a

  def up do
    for table <- @tables do
      alter table(table) do
        modify :inserted_at, :naive_datetime_usec
        modify :updated_at, :naive_datetime_usec
      end
    end
  end

  def down do
    for table <- @tables do
      alter table(table) do
        modify :inserted_at, :naive_datetime
        modify :updated_at, :naive_datetime
      end
    end
  end
end
