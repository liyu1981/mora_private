defmodule Mora.Recall do
  alias Mora.Recall.Filters
  alias Mora.Recall.Searchers
  alias Mora.Recall.QueryBuilder

  def recall_ads(
        %{
          recall: %{type: "keyword", expr: expr}
        } = req
      ) do
    recall_ads(req |> Map.put(:recall_query, QueryBuilder.build_recall_query(:keyword, expr)))
  end

  def recall_ads(%{recall: %{type: "category", expr: expr}} = req) do
    recall_ads(req |> Map.put(:recall_query, QueryBuilder.build_recall_query(:category, expr)))
  end

  def recall_ads(%{recall: %{type: "custom_query", query: query}} = req) do
    recall_ads(
      req
      |> Map.put(:recall_query, QueryBuilder.build_recall_query(:custom_query, query))
    )
  end

  def recall_ads(
        adp_id,
        %{
          type: _,
          objective: objective,
          recall: _,
          recall_query: recall_query,
          slots: slots,
          user_id: user_id,
          session_id: session_id
        } = req
      ) do
    ads_recalled =
      Searchers.GeneralSearcher.search_ads(adp_id, objective, recall_query, slots)
      |> Filters.AudienceFilter.filter(adp_id, user_id, session_id)

    req |> Map.put(:ads_recalled, ads_recalled)
  end
end
