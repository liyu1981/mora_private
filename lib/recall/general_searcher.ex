defmodule Mora.Recall.GeneralSearcher do
  require Logger

  alias Mora.Repo.AdAd
  alias Mora.Recall.OpensearchSearcher
  alias Mora.Recall.RuntimeParams

  import Ecto.Query

  def search_ads(adp_id, objective, query, slots) do
    batch_size = RuntimeParams.get_recall_batch_size!()

    opensearch_scroll_fn = fn start ->
      search_results =
        OpensearchSearcher.search(adp_id, objective, query, slots, batch_size, start)

      Logger.debug("Opensearch search results: #{inspect(search_results)}")

      case search_results do
        {:ok, %Snap.SearchResponse{hits: %Snap.Hits{hits: results}}} ->
          l = length(results)

          if l == 0 do
            {:ok, [], 0}
          else
            if l + start >= batch_size do
              {:ok, results, 0}
            else
              {:ok, results, l + start}
            end
          end

        {:error, reason} ->
          {:error, reason}
      end
    end

    fetch_search_results!(opensearch_scroll_fn, 0, [])
  rescue
    e in Mora.Redix.RedixKeyError ->
      Logger.error("Failed to get recall batch size: #{e.message}")
      []

    e in RuntimeError ->
      Logger.error("Failed to search ads: #{e.message}")
      []
  end

  def fetch_search_results(search_scroll_fn, cursor \\ 0, acc \\ []) do
    case search_scroll_fn.(cursor) do
      {:ok, [], _next_cursor} ->
        Enum.reverse(acc)

      {:ok, results, 0} ->
        Enum.reverse(results ++ acc)

      {:ok, results, next_cursor} ->
        fetch_search_results(search_scroll_fn, next_cursor, results ++ acc)

      {:error, reason} ->
        {:error, reason}
    end
  end

  def fetch_search_results!(search_scroll_fn, cursor \\ nil, acc \\ []) do
    case fetch_search_results(search_scroll_fn, cursor, acc) do
      {:error, reason} ->
        raise RuntimeError, "Failed to search ads: #{inspect(reason)}"

      results ->
        results
    end
  end

  def validate_activity(opensearch_results) do
    ad_ids = Enum.map(opensearch_results, fn result -> result["_id"] end)

    q =
      from a in AdAd,
        where: a.ad_ad_id in ^ad_ids and a.status == :active,
        select: a.ad_ad_id

    active_ad_id_set = Mora.Repo.all(q) |> MapSet.new()

    opensearch_results
    |> Enum.filter(fn result ->
      ad_id = result["_id"]
      MapSet.member?(active_ad_id_set, ad_id)
    end)
  end
end
