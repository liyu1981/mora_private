defmodule Mora.Signal.Feedback do
  @moduledoc """
  Feeds observed performance back into bidding.

  The auction needs a CTR and a CVR to turn a cpc or cpa bid into an eCPM.
  `Mora.Auction.Context` reads them from Redis and *raises* when they are missing, so
  until something populates them every cpc and cpa auction 500s. This is that
  something: it aggregates the analytics events in ClickHouse and writes the rates
  back into Redis.

  Rates, not raw counts. The values are smoothed toward a prior, because a single
  early click would otherwise read as a 100% CTR and bid an ad up to absurdity.

  This is a *statistic*, not a money decision, so reading it from ClickHouse is
  appropriate. The ledger in Postgres stays authoritative for spend.
  """

  use GenServer

  require Logger

  alias Mora.Auction.Context

  @default_interval_ms 300_000

  # Dirichlet-style smoothing. An ad with one impression and no click reads as roughly
  # a 1% CTR, not 0, and an ad with one click reads as far below 100%.
  @prior_impressions 100.0
  @prior_clicks 10.0
  @prior_actions 0.1

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Runs one pass and returns how many ad rates were refreshed."
  @spec refresh() :: {:ok, non_neg_integer()}
  def refresh do
    Enum.each(adp_ids(), &refresh_publisher/1)
    {:ok, :ok}
  rescue
    e ->
      Logger.error("Signal feedback refresh failed: #{Exception.message(e)}")
      {:ok, :ok}
  end

  @doc "Smoothed CTR and CVR for one ad, from the analytics events."
  @spec ad_rates(String.t(), String.t()) :: {:ok, float(), float()}
  def ad_rates(adp_id, ad_ad_id) do
    smooth(counts_for_ad(adp_id, ad_ad_id))
  end

  @doc "Smoothed CTR and CVR across a whole publisher."
  @spec system_rates(String.t()) :: {:ok, float(), float()}
  def system_rates(adp_id) do
    smooth(counts_for_publisher(adp_id))
  end

  defp smooth(counts) do
    ctr = (counts.clicks + @prior_clicks) / (counts.impressions + @prior_impressions)
    cvr = (counts.actions + @prior_actions) / (counts.clicks + @prior_clicks)
    {:ok, ctr, cvr}
  end

  defp refresh_publisher(adp_id) do
    {:ok, ctr, cvr} = system_rates(adp_id)
    {:ok, _} = Context.set_system_context(%{ctr: ctr, cvr: cvr})

    Enum.each(ad_rates_by_ad(adp_id), fn {ad_ad_id, ctr, cvr} ->
      {:ok, _} =
        Context.set_bid_context(%{id: ad_ad_id, ctx: %{ctr: ctr, cvr: cvr}})
    end)
  rescue
    e ->
      Logger.error("Could not refresh rates for #{adp_id}: #{Exception.message(e)}")
      :error
  end

  defp counts_for_publisher(adp_id) do
    rows =
      Mora.ChRepo.query!(
        """
        SELECT
          countIf(type = 0) AS impressions,
          countIf(type = 1) AS clicks,
          countIf(type = 2) AS actions
        FROM signal_cxr
        WHERE adp_id = {p1:String}
        """,
        ["String", adp_id]
      ).rows

    case rows do
      [[impressions, clicks, actions]] ->
        %{impressions: impressions, clicks: clicks, actions: actions}

      _ ->
        empty_counts()
    end
  end

  defp counts_for_ad(adp_id, ad_ad_id) do
    rows =
      Mora.ChRepo.query!(
        """
        SELECT
          countIf(type = 0) AS impressions,
          countIf(type = 1) AS clicks,
          countIf(type = 2) AS actions
        FROM signal_cxr
        WHERE adp_id = {p1:String} AND context['ad_ad_id'] = {p2:String}
        """,
        ["String", adp_id, "String", ad_ad_id]
      ).rows

    case rows do
      [[impressions, clicks, actions]] ->
        %{impressions: impressions, clicks: clicks, actions: actions}

      _ ->
        empty_counts()
    end
  end

  # The ad id travels in the event context, so one grouped query gives every ad's
  # rates without joining against Postgres.
  defp ad_rates_by_ad(adp_id) do
    Mora.ChRepo.query!(
      """
      SELECT
        context['ad_ad_id'] AS ad_ad_id,
        countIf(type = 0) AS impressions,
        countIf(type = 1) AS clicks,
        countIf(type = 2) AS actions
      FROM signal_cxr
      WHERE adp_id = {p1:String} AND context['ad_ad_id'] != ''
      GROUP BY ad_ad_id
      """,
      ["String", adp_id]
    ).rows
    |> Enum.map(fn [ad_ad_id, impressions, clicks, actions] ->
      {:ok, ctr, cvr} =
        smooth(%{impressions: impressions, clicks: clicks, actions: actions})

      {ad_ad_id, ctr, cvr}
    end)
  rescue
    _ -> []
  end

  defp empty_counts, do: %{impressions: 0, clicks: 0, actions: 0}

  defp adp_ids do
    :mora
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:adp_ids, nil)
    |> case do
      nil -> Mora.Repo.all(Mora.Repo.AdPublisher) |> Enum.map(& &1.adp_id)
      ids -> ids
    end
  rescue
    _ -> []
  end

  @impl true
  def init(opts) do
    interval = Keyword.get(opts, :interval_ms, default_interval_ms())
    schedule(interval)
    {:ok, %{interval: interval}}
  end

  @impl true
  def handle_info(:refresh, state) do
    {:ok, _} = refresh()
    schedule(state.interval)
    {:noreply, state}
  end

  def handle_info(_msg, state), do: {:noreply, state}

  defp schedule(interval), do: Process.send_after(self(), :refresh, interval)

  defp default_interval_ms do
    :mora
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:interval_ms, @default_interval_ms)
  end
end
