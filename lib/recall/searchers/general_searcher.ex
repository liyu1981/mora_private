defmodule Mora.Recall.Searchers.GeneralSearcher do
  require Logger

  def search_ads(objective, query, slots) do
    final_query = build_final_query(objective, query, slots)

    case Snap.Search.search(Mora.OpenSearch, Mora.OpenSearch.general_ads_index(), final_query) do
      {:ok, results} ->
        results

      {:error, reason} ->
        Logger.error("Failed to search ads: #{inspect(reason)}")
        []

      _ ->
        []
    end
  end

  def build_final_query(objective, query, slots) do
    %{
      "query" => %{
        "bool" => %{
          "must" =>
            ([]
             |> build_objective_term_query(objective)
             |> build_slots_term_query(slots)) ++ query
        }
      }
    }
  end

  def build_objective_term_query(qlist, objective) do
    qlist ++ [%{"term" => %{"objective" => objective}}]
  end

  def build_slots_term_query(qlist, []) do
    qlist
  end

  def build_slots_term_query(qlist, [slot | rest_slots]) do
    (qlist ++ [%{"term" => %{"slots" => slot}}])
    |> build_slots_term_query(rest_slots)
  end
end
