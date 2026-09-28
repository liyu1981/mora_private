defmodule Mix.Tasks.Mora.Bootstrap do
  use Mix.Task

  @shortdoc "Seeds Redis with the runtime context recall and the auction require"

  @moduledoc """
  Seeds the Redis keys the serving path reads but does not itself produce.

  Without this, `Mora.Auction.Context.get_system_context/1` raises
  "System CTR not found" on the first cpc or cpa bid, and
  `Mora.Recall.RuntimeParams.get_recall_batch_size!/0` raises on the first recall —
  both return a 500 rather than a sane default.

      mix mora.bootstrap
      mix mora.bootstrap --force   # overwrite values that already exist

  The task is idempotent: existing keys are left alone unless `--force` is given.
  """

  @default_system_ctr 0.01
  @default_system_cvr 0.001
  @default_recall_batch_size 80
  @default_recall_max_results 1000

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")
    force = "--force" in args

    IO.puts("Bootstrapping Mora runtime context into Redis...\n")

    seed_system_context(force)
    seed_recall_params(force)
    seed_recall_max_results(force)

    IO.puts("\n✅ Bootstrap complete.")
  end

  defp seed_system_context(force) do
    alias Mora.Auction.Context

    ctr = fetch_float(Context.get_key_system_ctr())
    cvr = fetch_float(Context.get_key_system_cvr())

    if not force and not is_nil(ctr) and not is_nil(cvr) do
      IO.puts("  system ctr/cvr  already set (ctr=#{ctr}, cvr=#{cvr}); use --force to overwrite")
    else
      {:ok, _} = Context.set_system_context(%{ctr: @default_system_ctr, cvr: @default_system_cvr})
      IO.puts("  system ctr/cvr  ctr=#{@default_system_ctr} cvr=#{@default_system_cvr}")
    end
  end

  defp seed_recall_params(force) do
    alias Mora.Recall.RuntimeParams

    key = RuntimeParams.key_recall_batch_size()
    existing = fetch(key)

    if not force and not is_nil(existing) do
      IO.puts("  recall batch    already set (#{existing}); use --force to overwrite")
    else
      {:ok, _} = RuntimeParams.set_recall_batch_size(@default_recall_batch_size)
      IO.puts("  recall batch    #{@default_recall_batch_size} (#{key})")
    end
  end

  defp seed_recall_max_results(force) do
    alias Mora.Recall.RuntimeParams

    key = RuntimeParams.key_recall_max_results()
    existing = fetch(key)

    if not force and not is_nil(existing) do
      IO.puts("  recall cap      already set (#{existing}); use --force to overwrite")
    else
      {:ok, _} = RuntimeParams.set_recall_max_results(@default_recall_max_results)
      IO.puts("  recall cap      #{@default_recall_max_results} (#{key})")
    end
  end

  defp fetch(key) do
    case Mora.Redix.get(key) do
      {:ok, value} -> value
      {:error, _} -> nil
    end
  end

  defp fetch_float(key) do
    case Mora.Redix.get_float(key) do
      {:ok, value} -> value
      {:error, _} -> nil
    end
  end
end
