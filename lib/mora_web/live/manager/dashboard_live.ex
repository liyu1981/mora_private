defmodule MoraWeb.Manager.DashboardLive do
  @moduledoc """
  The manager's landing page: today's spend against cap, delivery counts, rates,
  a daily spend series, and the per-campaign breakdown.

  The money numbers come from `Mora.Manager.Report` — the authoritative Postgres
  ledger and its rollup — so the page shows what the ledger charged, with the
  freshness watermark rendered rather than hidden: when the rollup lags the
  ledger, the page says so.

  The delivery numbers come from `Mora.Manager.DeliveryReport` — the ClickHouse
  analytics copy — and are labelled approximate throughout: they count what was
  fired, are eventually consistent, and are absent on a node without the
  analytics store. When that store is unreachable the section degrades to a note
  rather than crashing the page, because a dashboard that cannot render is worse
  than one that admits a gap.
  """

  use MoraWeb, :live_view

  import MoraWeb.Manager.Helpers

  # aliased before embed_templates: the templates are compiled in place and can
  # only see names bound above them
  alias Mora.Manager.DeliveryReport
  alias Mora.Manager.Report

  embed_templates "dashboard_live/*"

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :days, 7)}
  end

  # embedded templates are function components; render/1 dispatches to the one
  # for this live_action
  @impl true
  def render(assigns), do: index(assigns)

  @impl true
  def handle_params(params, _url, socket) do
    # a window picker: 7, 30 or 90 days, defaulted and clamped so a hand-edited
    # URL cannot ask for an unbounded scan
    days =
      case Integer.parse(params["days"] || "") do
        {n, ""} when n in [7, 30, 90] -> n
        _ -> 7
      end

    {:noreply, load(assign(socket, :days, days))}
  end

  @impl true
  def handle_event("refresh", _params, socket) do
    {:noreply, load(socket)}
  end

  defp load(socket) do
    adp_id = socket.assigns.adp_id
    days = socket.assigns.days

    {:ok, window} = Report.parse_window(days_ago_iso(days), nil)
    summary = Report.summary(adp_id, window)
    series = Report.series(adp_id, window)
    campaigns = Report.by_campaign(adp_id, window, 10)

    # the analytics copy may not be on this node; unwrap to a map-or-nil so the
    # template branches on presence rather than matching a tuple
    delivery =
      case DeliveryReport.summary(adp_id, window) do
        {:ok, report} -> report
        {:error, :unavailable} -> nil
      end

    socket
    |> assign(
      page_title: "Dashboard",
      window: window,
      summary: summary,
      series: series,
      campaigns: campaigns,
      delivery: delivery,
      max_daily_spend: series |> Enum.map(& &1.spend_micros) |> Enum.max(fn -> 0 end)
    )
  end

  defp days_ago_iso(days) do
    DateTime.utc_now()
    |> DateTime.add(-days * 86_400, :second)
    |> DateTime.to_iso8601()
  end
end
