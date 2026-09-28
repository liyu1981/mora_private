defmodule Mora.Recall do
  alias Mora.Auction.Contract
  alias Mora.Recall.AudienceFilter
  alias Mora.Recall.GeneralSearcher
  alias Mora.Recall.QueryBuilder

  require Logger

  defmodule RecallImpl do
    alias Mora.Auction.Contract
    alias Mora.Recall.AudienceFilter
    alias Mora.Recall.GeneralSearcher

    require Logger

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
        |> RecallImpl.to_internal_ads()
        |> AudienceFilter.filter(adp_id, user_id, session_id)

      Logger.debug("Ads recalled: #{inspect(ads_recalled)}")

      pipeline
      |> Map.put(:ads_recalled, ads_recalled)
    end

    @doc """
    Projects raw OpenSearch hits into the canonical internal ad shape.

    A document that cannot be projected (no ad id, or an unrecognised
    `audience_target`) is dropped with a warning rather than failing the whole
    request, so one bad ad cannot take down a serve.
    """
    def to_internal_ads(hits) do
      hits
      |> Enum.map(fn hit ->
        try do
          Contract.from_hit(hit)
        rescue
          e in ArgumentError ->
            Logger.warning("Skipping ad that failed to project: #{Exception.message(e)}")
            nil
        end
      end)
      |> Enum.reject(&is_nil/1)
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
