defmodule Mix.Tasks.Mora.IndexAds do
  use Mix.Task

  @shortdoc "Indexes ads from Postgres into the OpenSearch ads index"

  @moduledoc """
  Projects the Postgres ad hierarchy into the OpenSearch ads index.

  This is the step that makes recall possible at all: the index is what
  `Mora.Recall` queries, and nothing else populates it (see `docs/audit.md` A6).

      mix mora.index_ads                 # index every ad
      mix mora.index_ads --adp adp1      # index one publisher's ads

  Run `mix mora.bootstrap` first, otherwise recall raises on the missing
  `mora:recall:batch_size` key.
  """

  alias Mora.Recall.AdsIndexer

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")

    adp_id =
      case OptionParser.parse!(args, strict: [adp: :string]) do
        {opts, _rest} -> opts[:adp]
      end

    case AdsIndexer.reindex(adp_id) do
      {:ok, _count} ->
        :ok

      {:error, reason} ->
        IO.puts("❌ Failed to index ads: #{inspect(reason)}")
        System.halt(1)
    end
  end
end
