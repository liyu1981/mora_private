defmodule Mora.Recall.OpensearchSearcher do
  @moduledoc """
  Builds and runs the OpenSearch recall query.

  Two details here are load-bearing:

    * slots are OR-ed. Requesting `[a, b]` means "eligible for a *or* b"; putting
      each slot in `must` required an ad to carry *every* requested slot, which
      silently under-recalled.
    * paging uses `search_after` over a stable sort (`_score` desc, `ad_ad_id` asc)
      rather than `from`/`size`. Without an explicit sort, `from` offsets are
      non-deterministic and deep pages both duplicate and drop hits.
  """

  alias Mora.OpenSearch.GeneralAdsIndex
  require Logger

  @sort [%{"_score" => "desc"}, %{"ad_ad_id" => "asc"}]

  @doc """
  Runs one page of the recall query.

  `cursor` is `nil` for the first page, or the `search_after` values taken from the
  last hit of the previous page.
  """
  def search(
        adp_id,
        objective,
        query,
        slots,
        page_size,
        cursor
      ) do
    final_query = build_final_query(adp_id, objective, query, slots, page_size, cursor)

    Logger.debug("Opensearch final query: #{inspect(final_query)}")

    Snap.Search.search(
      Mora.OpenSearch,
      GeneralAdsIndex.index_name(),
      final_query
    )
  end

  @doc """
  The `search_after` values for the next page, derived from the last hit.

  `Snap.Hit` exposes `score` and `id` but not the raw `sort` array; because the sort
  key is `[_score, ad_ad_id]` and `ad_ad_id` is the document `_id`, the cursor can be
  rebuilt from those two fields.
  """
  @spec next_cursor(term()) :: list() | nil
  def next_cursor(nil), do: nil
  def next_cursor([]), do: nil

  def next_cursor(hits) when is_list(hits) do
    case List.last(hits) do
      nil -> nil
      hit -> [Map.get(hit, :score), Map.get(hit, :id)]
    end
  end

  def build_final_query(
        adp_id,
        objective,
        query,
        slots,
        page_size,
        cursor
      ) do
    must_clauses =
      []
      |> build_active_term_query()
      |> build_adp_term_query(adp_id)
      |> build_objective_term_query(objective)
      |> build_slots_should_query(slots)
      |> append_query_clauses(query)

    %{
      "query" => %{"bool" => %{"must" => must_clauses}},
      "sort" => @sort,
      "size" => page_size,
      # recall does not need the total hit count, and counting it on every page is
      # wasted work when paging deep
      "track_total_hits" => false
    }
    |> put_search_after(cursor)
  end

  # `search_after` is only legal alongside a sort, which is always present above.
  defp put_search_after(query, nil), do: query
  defp put_search_after(query, cursor), do: Map.put(query, "search_after", cursor)

  # a bare slot list is still accepted, and is treated as "any of these slots"
  defp append_query_clauses(clauses, nil), do: clauses
  defp append_query_clauses(clauses, []), do: clauses

  defp append_query_clauses(clauses, query) when is_list(query) do
    clauses ++ query
  end

  defp append_query_clauses(clauses, query) do
    clauses ++ [query]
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

  # A request listing several slots means the ad is eligible for *any* of them.
  defp build_slots_should_query(qlist, []), do: qlist

  defp build_slots_should_query(qlist, slots) when is_list(slots) do
    should = Enum.map(slots, fn slot -> %{"term" => %{"slots" => slot}} end)

    qlist ++
      [
        %{"bool" => %{"should" => should, "minimum_should_match" => 1}}
      ]
  end

  defp build_slots_should_query(qlist, slot) do
    build_slots_should_query(qlist, [slot])
  end
end
