defmodule Mora.Recall.GeneralSearcher do
  require Logger

  def search_ads(adp_id, objective, query, slots) do
    final_query = build_final_query(adp_id, objective, query, slots)

    case Snap.Search.search(Mora.OpenSearch, Mora.OpenSearch.general_ads_index(), final_query) do
      {:ok, %{hits: results}} ->
        results

      {:error, reason} ->
        Logger.error("Failed to search ads: #{inspect(reason)}")
        []

      _ ->
        []
    end
  end

  def build_final_query(adp_id, objective, query, slots) do
    must_clauses =
      []
      |> build_adp_term_query(adp_id)
      |> build_objective_term_query(objective)
      |> build_slots_term_query(slots)

    must_clauses =
      if is_list(query) do
        must_clauses ++ query
      else
        must_clauses ++ [query]
      end

    %{
      "query" => %{
        "bool" => %{
          "must" => must_clauses
        }
      }
    }
  end

  def build_adp_term_query(qlist, adp_id) do
    qlist ++ [%{"term" => %{"adp_id" => adp_id}}]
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
