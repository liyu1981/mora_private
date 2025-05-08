defmodule Mora.Recall.OpensearchSearcher do
  require Logger

  @default_batch_size 80
  @default_start 0

  def search(
        adp_id,
        objective,
        query,
        slots,
        batch_size \\ @default_batch_size,
        start \\ @default_start
      ) do
    final_query = build_final_query(adp_id, objective, query, slots, batch_size, start)
    Snap.Search.search(Mora.OpenSearch, Mora.OpenSearch.general_ads_index(), final_query)
  end

  def build_final_query(
        adp_id,
        objective,
        query,
        slots,
        batch_size \\ @default_batch_size,
        start \\ @default_start
      ) do
    must_clauses =
      []
      |> build_active_term_query()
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
      },
      "from" => start,
      "size" => batch_size
    }
  end

  def build_active_term_query(qlist) do
    qlist ++ [%{"term" => %{"status" => "active"}}]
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
