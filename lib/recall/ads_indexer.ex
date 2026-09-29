defmodule Mora.Recall.AdsIndexer do
  @moduledoc """
  Writes the ads index in OpenSearch from the Postgres campaign tables.

  Currently driven by an explicit call (the `mix mora.index_ads` task) rather than a
  change-data-capture feed; see `docs/roadmap.md` for the follow-up. Keeping the write
  side behind this module means a CDC consumer can replace the task without changing
  anything downstream.
  """

  require Logger

  import Ecto.Query

  alias Mora.Recall.AdsProjector
  alias Mora.Recall.GeneralAdsIndex
  alias Mora.Repo
  alias Mora.Repo.AdAd
  alias Mora.Repo.AdCampaign
  alias Mora.Repo.AdCreative

  @doc """
  Indexes every ad, scoped to `adp_id` when given.

  Returns `{:ok, count}` or `{:error, reason}`. Ads belonging to an inactive campaign
  are indexed too, but with a non-active `status` so the recall query excludes them —
  an ad appearing when its campaign is paused would be a revenue bug.
  """
  @spec reindex(String.t() | nil, String.t() | nil) :: {:ok, non_neg_integer()} | {:error, term()}
  def reindex(adp_id \\ nil, target \\ nil) do
    # a target lets a reindex fill a new physical index while the alias still points
    # at the old one, so recall never sees a gap
    with :ok <- (target && GeneralAdsIndex.do_put_mapping(target)) || GeneralAdsIndex.ensure!(),
         {:ok, count} <- index_documents(documents(adp_id), target) do
      IO.puts("✅ Indexed #{count} ad(s) into #{target || GeneralAdsIndex.index_name()}")
      {:ok, count}
    end
  end

  @doc "Builds the index documents for the given publisher scope."
  @spec documents(String.t() | nil) :: [map()]
  def documents(adp_id \\ nil) do
    ads_query(adp_id)
    |> Repo.all()
    |> Enum.map(fn {ad, campaign, creative} ->
      AdsProjector.to_document(ad, campaign, creative)
    end)
  end

  # The publisher filter is applied conditionally: `or is_nil(^x) or col == ^x` is
  # unsafe in Ecto, so the clause is only added when there is a filter to add.
  defp ads_query(adp_id) do
    base =
      from ad in AdAd,
        left_join: c in AdCampaign,
        on: c.ad_campaign_id == ad.cid,
        left_join: cr in AdCreative,
        on: cr.ad_creative_id == ad.creative_id

    base =
      if is_nil(adp_id) do
        base
      else
        where(base, [ad], ad.adp_id == ^adp_id)
      end

    select(base, [ad, c, cr], {ad, c, cr})
  end

  @doc "Indexes a pre-built list of documents, refreshing so they are immediately visible."
  @spec index_documents([map()], String.t() | nil) :: {:ok, non_neg_integer()} | {:error, term()}
  def index_documents(docs, target \\ nil)

  def index_documents([], _target), do: {:ok, 0}

  def index_documents(docs, target) do
    results =
      Enum.map(docs, fn doc ->
        # refresh=true so a freshly indexed ad is visible to the very next recall,
        # which matters for the seed-then-serve development loop
        Snap.Document.index(
          Mora.OpenSearch,
          target || GeneralAdsIndex.index_name(),
          doc,
          doc["ad_ad_id"],
          [{"refresh", "true"}]
        )
      end)

    case Enum.filter(results, &match?({:error, _}, &1)) do
      [] ->
        {:ok, length(docs)}

      errors ->
        Enum.each(errors, fn {_, reason} ->
          Logger.error("Failed to index ad: #{inspect(reason)}")
        end)

        {:error, errors}
    end
  end
end
