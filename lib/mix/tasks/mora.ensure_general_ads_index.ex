defmodule Mix.Tasks.Mora.EnsureGeneralAdsIndex do
  use Mix.Task

  alias Mora.Recall.GeneralAdsIndex

  @shortdoc "Ensures that the OpenSearch general_ads index exists"

  @moduledoc """
  Mix task to ensure the OpenSearch index 'general_ads_index' is created if it doesn't exist.

  Usage:
      mix mora.ensure_general_ads_index
  """

  def run(_args) do
    # Start the app to ensure dependencies (like Redix or Snap) are running
    Mix.Task.run("app.start")

    :ok = GeneralAdsIndex.ensure!()
    IO.puts("✅ Ensured OpenSearch general ads index exists!")
  rescue
    e ->
      IO.puts(
        "❌ Failed to ensure OpenSearch general ads index:\n  #{Exception.format(:error, e, __STACKTRACE__)}"
      )

      System.halt(1)
  end
end
