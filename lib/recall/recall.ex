defmodule Mora.Recall do
  alias Mora.Recall.Filters
  alias Mora.Recall.Searchers

  def recall_ads(
        %{
          objective: objective,
          query: query,
          slots: slots,
          user_id: user_id,
          session_id: session_id
        } = _req
      ) do
    Searchers.GeneralSearcher.search_ads(objective, query, slots)
    |> Filters.AudienceFilter.filter(user_id, session_id)
  end
end
