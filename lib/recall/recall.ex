defmodule Mora.Recall do
  alias Mora.Recall.AudienceFilter
  alias Mora.Recall.GeneralSearcher
  alias Mora.Recall.QueryBuilder

  require Logger

  defmodule RecallImpl do
    def recall_ads_impl(
          %{
            adp_id: adp_id,
            objective: objective,
            recall: _,
            recall_query: recall_query,
            slots: slots,
            user_id: user_id,
            session_id: session_id
          } = pipeline
        ) do
      ads_recalled =
        GeneralSearcher.search_ads(adp_id, objective, recall_query, slots)
        |> AudienceFilter.filter(adp_id, user_id, session_id)

      Logger.debug("Ads recalled: #{inspect(ads_recalled)}")

      pipeline
      |> Map.put(:ads_recalled, ads_recalled)
    end
  end

  def recall_ads(
        %{
          recall: %{type: "keyword", expr: expr}
        } = pipeline
      ) do
    RecallImpl.recall_ads_impl(
      pipeline
      |> Map.put(:recall_query, QueryBuilder.build_recall_query(:keyword, expr))
    )
  end

  def recall_ads(%{recall: %{type: "category", expr: expr}} = pipeline) do
    RecallImpl.recall_ads_impl(
      pipeline
      |> Map.put(:recall_query, QueryBuilder.build_recall_query(:category, expr))
    )
  end

  def recall_ads(%{recall: %{type: "custom_query", query: query}} = pipeline) do
    RecallImpl.recall_ads_impl(
      pipeline
      |> Map.put(:recall_query, QueryBuilder.build_recall_query(:custom_query, query))
    )
  end
end
