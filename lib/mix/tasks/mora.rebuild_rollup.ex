defmodule Mix.Tasks.Mora.RebuildRollup do
  use Mix.Task

  @shortdoc "Rebuilds the daily spend rollup from the authoritative ledger"

  @moduledoc """
  Rebuilds `ad_spend_daily` by aggregating the append-only `ad_spend_ledger`.

  The rollup is a cache that keeps pacing queries off an unbounded table, and the
  ledger is the record it is derived from. It is populated as spend is written, so it
  starts empty on a fresh database while the ledger may already hold history — which
  means `Mora.Budget.spent_between/3` under-reports until this has been run.

  Run it once after introducing the rollup, and whenever a ledger backfill or a
  restore has left the two disagreeing.

      mix mora.rebuild_rollup
  """

  @impl Mix.Task
  def run(_args) do
    Mix.Task.run("app.start")

    # rebuild_rollup/0 raises on a database failure rather than returning an error
    # tuple, so there is no {:error, _} case to match on here
    {:ok, count} = Mora.Budget.rebuild_rollup()
    IO.puts("✅ Rebuilt the daily rollup from the ledger (#{count} day/ad row(s))")
  end
end
