defmodule MoraApi.Controllers.Manager.Metrics do
  @moduledoc """
  The metrics endpoints: spend, delivery, and rates, per tenant / campaign / ad,
  over a time window.

  All numbers come from the authoritative Postgres ledger and its daily rollup —
  see `Mora.Manager.Report` for why the ClickHouse analytics copy is deliberately
  not read here. Every response carries a freshness watermark, because the rollup
  is a cache of the ledger and an operator staring at a number deserves to know
  whether it has caught up.
  """

  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias Mora.Manager.Report
  alias MoraApi.Controllers.Manager
  alias MoraApi.Controllers.ManagerSchemas

  tags(["manager", "metrics"])

  @window_params [
    from: [
      in: :query,
      schema: %OpenApiSpex.Schema{type: :string, format: :date_time},
      description:
        "window start (ISO8601 date or datetime; default: #{Report.default_window_days()} days before to)"
    ],
    to: [
      in: :query,
      schema: %OpenApiSpex.Schema{type: :string, format: :date_time},
      description: "window end (ISO8601 date or datetime; default: now)"
    ],
    limit: [
      in: :query,
      schema: %OpenApiSpex.Schema{type: :integer},
      description: "breakdown row cap (default 100, max 500; ignored by summary/series)"
    ]
  ]

  operation :summary,
    summary: "Tenant-wide spend, delivery counts and rates for a window",
    parameters: @window_params,
    responses: [
      ok: {"summary", "application/json", ManagerSchemas.MetricsSummary},
      unprocessable_entity: {"invalid window", "application/json", ManagerSchemas.Error}
    ]

  def summary(conn, params) do
    tenant = Manager.tenant!(conn)

    case window(params) do
      {:ok, window} -> Manager.respond(conn, {:ok, Report.summary(tenant, window)})
      error -> Manager.respond(conn, error)
    end
  end

  operation :campaigns,
    summary: "Per-campaign breakdown for a window",
    parameters: @window_params,
    responses: [
      ok: {"campaign metrics", "application/json", ManagerSchemas.MetricsBreakdown},
      unprocessable_entity: {"invalid window", "application/json", ManagerSchemas.Error}
    ]

  def campaigns(conn, params) do
    tenant = Manager.tenant!(conn)

    case window(params) do
      {:ok, window} ->
        Manager.respond(conn, {:ok, Report.by_campaign(tenant, window, limit(params))})

      error ->
        Manager.respond(conn, error)
    end
  end

  operation :ads,
    summary: "Per-ad breakdown for a window",
    parameters: @window_params,
    responses: [
      ok: {"ad metrics", "application/json", ManagerSchemas.MetricsBreakdown},
      unprocessable_entity: {"invalid window", "application/json", ManagerSchemas.Error}
    ]

  def ads(conn, params) do
    tenant = Manager.tenant!(conn)

    case window(params) do
      {:ok, window} -> Manager.respond(conn, {:ok, Report.by_ad(tenant, window, limit(params))})
      error -> Manager.respond(conn, error)
    end
  end

  operation :series,
    summary: "A daily time series of spend and delivery for a window",
    parameters: @window_params,
    responses: [
      ok: {"daily series", "application/json", ManagerSchemas.MetricsSeries},
      unprocessable_entity: {"invalid window", "application/json", ManagerSchemas.Error}
    ]

  def series(conn, params) do
    tenant = Manager.tenant!(conn)

    case window(params) do
      {:ok, window} -> Manager.respond(conn, {:ok, Report.series(tenant, window)})
      error -> Manager.respond(conn, error)
    end
  end

  defp window(params) do
    Report.parse_window(params["from"], params["to"])
  end

  defp limit(params) do
    case Integer.parse(params["limit"] || "") do
      {n, ""} when n > 0 -> min(n, 500)
      _ -> 100
    end
  end
end
