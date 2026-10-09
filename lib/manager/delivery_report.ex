defmodule Mora.Manager.DeliveryReport do
  @moduledoc """
  Delivery metrics from the ClickHouse analytics copy: how many events fired,
  grouped by campaign or ad.

  This is the *volume* story the ledger cannot tell. The Postgres ledger records
  what was billed (see `Mora.Manager.Report`); ClickHouse records what was fired,
  including the impressions that never became spend — a lost pixel, a reservation
  that expired before the impression landed. Both are true, of different things,
  and this module never lets one masquerade as the other.

  Three rules:

    * **Eventually consistent, and it says so.** Every response carries
      `consistent: false`: a ClickHouse read can lag the fire by seconds. A number
      that disagrees with the ledger is not lying, it is early.
    * **Bounded by retention.** `signal_cxr` has a 180-day TTL; a request reaching
      further back is truncated to the retention edge and the truncation is
      reported, not hidden — a silently shortened window would under-report and
      look like a delivery drop.
    * **It degrades, it does not fail.** The analytics copy lives on the pixel
      path; a serving-only node has no ClickHouse. When the store is unreachable
      the read returns `{:error, :unavailable}` rather than raising, so the
      dashboard can say "not available on this node" instead of crashing.

  The queries reuse the shapes `Mora.Signal.Feedback` already runs, and group by
  the `context` map the consumer writes (`ad_campaign_id`, `ad_ad_id`) — no join
  back to Postgres, because a reporting query that needs both stores to agree
  before it can answer is a query that cannot answer during an outage.
  """

  require Logger

  @retention_days 180

  @doc "How long `signal_cxr` keeps events, in days. A request older is truncated."
  def retention_days, do: @retention_days

  @type window :: %{from: DateTime.t(), to: DateTime.t()}

  @doc """
  Tenant-wide event counts for a window: impressions, clicks, actions.

  Returns `{:ok, %{events: counts, window: effective_window, truncated: bool,
  consistent: false}}`, or `{:error, :unavailable}` when the analytics store
  cannot be reached.
  """
  @spec summary(String.t(), window()) :: {:ok, map()} | {:error, :unavailable}
  def summary(adp_id, %{from: from, to: to}) do
    {from, to, truncated} = bounded_window(from, to)

    query(
      """
      SELECT
        countIf(type = 0) AS impressions,
        countIf(type = 1) AS clicks,
        countIf(type = 2) AS actions
      FROM signal_cxr
      WHERE adp_id = {p1:String}
        AND timestamp >= parseDateTime64BestEffort({p2:String})
        AND timestamp < parseDateTime64BestEffort({p3:String})
      """,
      %{p1: adp_id, p2: iso(from), p3: iso(to)}
    )
    |> case do
      {:ok, [[impressions, clicks, actions]]} ->
        {:ok,
         %{
           events: %{impressions: impressions, clicks: clicks, actions: actions},
           window: %{from: from, to: to},
           truncated: truncated,
           # the analytics copy is eventually consistent, always
           consistent: false
         }}

      {:ok, _other} ->
        {:ok, empty_summary(from, to, truncated)}

      {:error, _reason} ->
        {:error, :unavailable}
    end
  end

  @doc """
  Per-campaign event counts for a window, grouped by the `ad_campaign_id` the
  consumer wrote into each event's context.

  Events with no campaign attribution are returned under the empty key so they
  are visible rather than dropped: an unattributed event is exactly what an
  operator is hunting when totals do not add up.
  """
  @spec by_campaign(String.t(), window()) :: {:ok, [map()]} | {:error, :unavailable}
  def by_campaign(adp_id, %{from: from, to: to}) do
    {from, to, truncated} = bounded_window(from, to)

    query(
      """
      SELECT
        context['ad_campaign_id'] AS campaign_id,
        countIf(type = 0) AS impressions,
        countIf(type = 1) AS clicks,
        countIf(type = 2) AS actions
      FROM signal_cxr
      WHERE adp_id = {p1:String}
        AND timestamp >= parseDateTime64BestEffort({p2:String})
        AND timestamp < parseDateTime64BestEffort({p3:String})
      GROUP BY campaign_id
      """,
      %{p1: adp_id, p2: iso(from), p3: iso(to)}
    )
    |> case do
      {:ok, rows} ->
        {:ok,
         Enum.map(rows, fn [campaign_id, impressions, clicks, actions] ->
           %{
             campaign_id: campaign_id,
             events: %{impressions: impressions, clicks: clicks, actions: actions},
             truncated: truncated,
             consistent: false
           }
         end)}

      {:error, _reason} ->
        {:error, :unavailable}
    end
  end

  @doc "Per-ad event counts for a window, grouped by the `ad_ad_id` in each event's context."
  @spec by_ad(String.t(), window()) :: {:ok, [map()]} | {:error, :unavailable}
  def by_ad(adp_id, %{from: from, to: to}) do
    {from, to, truncated} = bounded_window(from, to)

    query(
      """
      SELECT
        context['ad_ad_id'] AS ad_ad_id,
        countIf(type = 0) AS impressions,
        countIf(type = 1) AS clicks,
        countIf(type = 2) AS actions
      FROM signal_cxr
      WHERE adp_id = {p1:String}
        AND timestamp >= parseDateTime64BestEffort({p2:String})
        AND timestamp < parseDateTime64BestEffort({p3:String})
      GROUP BY ad_ad_id
      """,
      %{p1: adp_id, p2: iso(from), p3: iso(to)}
    )
    |> case do
      {:ok, rows} ->
        {:ok,
         Enum.map(rows, fn [ad_ad_id, impressions, clicks, actions] ->
           %{
             ad_id: ad_ad_id,
             events: %{impressions: impressions, clicks: clicks, actions: actions},
             truncated: truncated,
             consistent: false
           }
         end)}

      {:error, _reason} ->
        {:error, :unavailable}
    end
  end

  @doc """
  A daily event series for the window, dense over the days the window covers.

  Days with no events appear as zero rows, so a chart has no holes to
  special-case — and a day that goes quiet is visible as a zero, not as a gap
  that could be mistaken for a rendering bug.
  """
  @spec series(String.t(), window()) :: {:ok, [map()]} | {:error, :unavailable}
  def series(adp_id, %{from: from, to: to}) do
    {from, to, truncated} = bounded_window(from, to)

    query(
      """
      SELECT
        toDate(timestamp) AS day,
        countIf(type = 0) AS impressions,
        countIf(type = 1) AS clicks,
        countIf(type = 2) AS actions
      FROM signal_cxr
      WHERE adp_id = {p1:String}
        AND timestamp >= parseDateTime64BestEffort({p2:String})
        AND timestamp < parseDateTime64BestEffort({p3:String})
      GROUP BY day
      ORDER BY day
      """,
      %{p1: adp_id, p2: iso(from), p3: iso(to)}
    )
    |> case do
      {:ok, rows} ->
        by_day =
          Map.new(rows, fn [day, impressions, clicks, actions] ->
            {normalize_day(day), %{impressions: impressions, clicks: clicks, actions: actions}}
          end)

        {:ok,
         from
         |> DateTime.to_date()
         |> Date.range(DateTime.to_date(DateTime.add(to, -1, :second)))
         |> Enum.map(fn day ->
           %{
             day: day,
             events: Map.get(by_day, day, %{impressions: 0, clicks: 0, actions: 0}),
             truncated: truncated,
             consistent: false
           }
         end)}

      {:error, _reason} ->
        {:error, :unavailable}
    end
  end

  ## Internals

  # A serving-only node has no ChRepo in its supervision tree, so the very first
  # step is to notice that rather than crash on a query to a dead pool. The result
  # is unwrapped to its rows here, so every caller matches on plain row lists.
  defp query(sql, params) do
    if Process.whereis(Mora.ChRepo) do
      %{rows: rows} = Mora.ChRepo.query!(sql, params)
      {:ok, rows}
    else
      {:error, :not_running}
    end
  rescue
    e ->
      Logger.warning("delivery report query failed: #{Exception.message(e)}")
      {:error, :unavailable}
  catch
    :exit, _reason ->
      # a pool that died between the whereis and the query
      {:error, :unavailable}
  end

  # Clips the window to the retention edge. The truncation is returned so the
  # caller can report it: a silently shortened window would under-report and
  # read as a delivery drop.
  defp bounded_window(from, to) do
    edge = DateTime.add(DateTime.utc_now(), -@retention_days * 86_400, :second)

    if DateTime.compare(from, edge) == :lt do
      {edge, to, true}
    else
      {from, to, false}
    end
  end

  defp empty_summary(from, to, truncated) do
    %{
      events: %{impressions: 0, clicks: 0, actions: 0},
      window: %{from: from, to: to},
      truncated: truncated,
      consistent: false
    }
  end

  # ClickHouse returns DateTime64 columns as strings over HTTP; the report speaks
  # Dates. A malformed value becomes nil rather than raising in a report.
  defp normalize_day(day) when is_binary(day) do
    case Date.from_iso8601(String.slice(day, 0, 10)) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp normalize_day(%Date{} = day), do: day
  defp normalize_day(_other), do: nil

  defp iso(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
end
