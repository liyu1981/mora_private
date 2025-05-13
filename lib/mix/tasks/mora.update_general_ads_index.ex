defmodule Mix.Tasks.Mora.UpdateGeneralAdsIndex do
  use Mix.Task

  @shortdoc "Updates the OpenSearch general_ads index"

  @moduledoc """
  Mix task to update the OpenSearch index 'general_ads_index' (mappings).

  Usage:
      mix mora.update_general_ads_index
  """

  def run(_args) do
    # Start the app to ensure dependencies (like Redix or Snap) are running
    Mix.Task.run("app.start")

    # Ensure the index exists
    Mix.Tasks.Mora.EnsureGeneralAdsIndex.run([])

    # Update the index
    Mora.OpenSearch.GeneralAdsIndex.ensure_index_mappings!()

    IO.puts("✅ Ensured & Updated OpenSearch general ads index!")
  rescue
    e ->
      IO.puts(
        "❌ Failed to update OpenSearch general ads index:\n  #{Exception.format(:error, e, __STACKTRACE__)}"
      )

      System.halt(1)
  end
end
