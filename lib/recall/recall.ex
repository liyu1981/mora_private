defmodule Mora.Recall do
  alias Mora.Recall.Filters
  alias Mora.Recall.Searchers

  def recall_ads(
        %{
          type: _,
          objective: objective,
          query: query,
          slots: slots,
          user_id: user_id,
          session_id: session_id
        } = req
      ) do
    ads_recalled =
      Searchers.GeneralSearcher.search_ads(objective, query, slots)
      |> Filters.AudienceFilter.filter(user_id, session_id)

    req |> Map.put(:ads_recalled, ads_recalled)
  end
end
