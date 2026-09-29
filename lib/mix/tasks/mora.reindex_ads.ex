defmodule Mix.Tasks.Mora.ReindexAds do
  use Mix.Task

  @shortdoc "Rebuilds the ads index behind its alias, without downtime"

  @moduledoc """
  Rebuilds the OpenSearch ads index while Mora keeps serving.

  Recall searches an alias, so a reindex is: build a new physical index, fill it, and
  atomically repoint the alias. Requests either see the old index or the new one — never
  neither, and never a half-written one. Reindexing in place would mean recall returns
  nothing for the duration.

      mix mora.reindex_ads                 # build, fill, swap, prune
      mix mora.reindex_ads --keep-orphans  # leave the old index in place
      mix mora.reindex_ads --version v2    # name the new index explicitly

  The old index is kept until you run `mix mora.reindex_ads --prune` or pass
  `--keep-orphans`, so a swap can be undone.
  """

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")

    {opts, _} =
      OptionParser.parse!(args,
        strict: [version: :string, keep_orphans: :boolean, prune: :boolean]
      )

    alias Mora.Recall.AdsIndexer
    alias Mora.Recall.GeneralAdsIndex

    previous = GeneralAdsIndex.current()
    version = opts[:version]

    if opts[:prune] do
      {:ok, pruned} = GeneralAdsIndex.prune_orphans()
      IO.puts("Pruned #{length(pruned)} orphaned index/indices")
      :ok
    else
      IO.puts("Rebuilding #{GeneralAdsIndex.index_name()} (was #{previous || "nothing"})")

      # build and fill the new index first; the alias is untouched until this succeeds
      {:ok, target} = GeneralAdsIndex.create_physical(version)
      # nil for adp_id: a reindex covers every publisher. The argument order
      # matters here — passing the target first would scope the query to a publisher
      # named after an index and silently index nothing.
      {:ok, count} = AdsIndexer.reindex(nil, target)

      case GeneralAdsIndex.swap_alias(target) do
        {:ok, _} ->
          IO.puts("✅ Repointed #{GeneralAdsIndex.index_name()} to #{target} (#{count} ads)")

          if opts[:keep_orphans] do
            IO.puts("Left #{previous} in place; prune it with --prune once you are happy")
          else
            {:ok, pruned} = GeneralAdsIndex.prune_orphans()
            IO.puts("Pruned #{length(pruned)} old index/indices")
          end

        {:error, reason} ->
          IO.puts("❌ Could not repoint the alias: #{inspect(reason)}")
          IO.puts("   #{GeneralAdsIndex.index_name()} still points at #{previous || "nothing"}")
          System.halt(1)
      end
    end
  end
end
