defmodule Mora.Recall.GeneralSearcher do
  @moduledoc """
  Pages through the recall query and returns the raw OpenSearch hits.

  Paging is bounded by a hard result cap so a broad recall cannot pull an unbounded
  number of candidates into the auction.
  """

  require Logger

  alias Mora.Recall.OpensearchSearcher
  alias Mora.Recall.RuntimeParams

  def search_ads(adp_id, objective, query, slots) do
    page_size = RuntimeParams.get_recall_batch_size!()
    max_results = RuntimeParams.get_recall_max_results()

    page_fn = fn cursor ->
      results = OpensearchSearcher.search(adp_id, objective, query, slots, page_size, cursor)

      Logger.debug("Opensearch search results: #{inspect(results)}")

      case results do
        {:ok, %Snap.SearchResponse{hits: %Snap.Hits{hits: []}}} ->
          {:ok, [], nil}

        {:ok, %Snap.SearchResponse{hits: %Snap.Hits{hits: hits}}} ->
          # a short page means the index is exhausted
          if length(hits) < page_size do
            {:ok, hits, nil}
          else
            {:ok, hits, OpensearchSearcher.next_cursor(hits)}
          end

        {:error, reason} ->
          {:error, reason}
      end
    end

    fetch_search_results!(page_fn, nil, [], max_results)
  rescue
    e in Mora.Redix.RedixKeyError ->
      Logger.error("Failed to get recall page size: #{e.message}")
      []

    e in RuntimeError ->
      Logger.error("Failed to search ads: #{e.message}")
      []
  end

  @doc """
  Walks the pages produced by `page_fn` until the index runs out or `max_results` is
  reached.

  `page_fn` takes a cursor (`nil` for the first page) and returns
  `{:ok, hits, next_cursor}` or `{:error, reason}`.
  """
  def fetch_search_results(page_fn, cursor \\ nil, acc \\ [], max_results \\ nil) do
    case page_fn.(cursor) do
      {:ok, [], _next_cursor} ->
        Enum.reverse(acc)

      {:ok, results, nil} ->
        Enum.reverse(results ++ acc)

      {:ok, results, next_cursor} ->
        acc = results ++ acc

        if cap_reached?(acc, max_results) do
          # acc is held reversed, so taking from the head keeps the newest results
          acc |> Enum.take(max_results)
        else
          fetch_search_results(page_fn, next_cursor, acc, max_results)
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  def fetch_search_results!(page_fn, cursor \\ nil, acc \\ [], max_results \\ nil) do
    case fetch_search_results(page_fn, cursor, acc, max_results) do
      {:error, reason} ->
        raise RuntimeError, "Failed to search ads: #{inspect(reason)}"

      results ->
        results
    end
  end

  defp cap_reached?(_acc, nil), do: false
  defp cap_reached?(acc, max_results), do: length(acc) >= max_results
end
