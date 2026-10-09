defmodule MoraApi.Controllers.Manager.DeliveryMetrics do
  @moduledoc """
  Delivery metrics from the ClickHouse analytics copy, as opposed to
  `MoraApi.Controllers.Manager.Metrics`, which reads the Postgres ledger.

  The split is the point: the ledger says what was *billed*, this says what was
  *fired*. Every response is marked `consistent: false` and, when a window reaches
  past the 180-day retention, `truncated: true` — the two facts an operator needs
  to read these numbers honestly.

  A node without the analytics store (a serving-only release) answers 503 with a
  message naming what is missing, rather than pretending the numbers are zero.
  """

  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias Mora.Manager.DeliveryReport
  alias Mora.Manager.Report
  alias MoraApi.Controllers.Manager
  alias MoraApi.Controllers.ManagerSchemas

  tags(["manager", "metrics", "delivery"])

  @window_params [
    from: [
      in: :query,
      schema: %OpenApiSpex.Schema{type: :string, format: :date_time},
      description: "window start (ISO8601; default 7 days back, clipped to retention)"
    ],
    to: [
      in: :query,
      schema: %OpenApiSpex.Schema{type: :string, format: :date_time},
      description: "window end (ISO8601; default now)"
    ],
    limit: [
      in: :query,
      schema: %OpenApiSpex.Schema{type: :integer},
      description: "breakdown row cap (default 100, max 500; ignored by summary/series)"
    ]
  ]

  operation :summary,
    summary: "Tenant-wide fired-event counts (impressions, clicks, actions)",
    parameters: @window_params,
    responses: [
      ok: {"delivery summary", "application/json", ManagerSchemas.DeliverySummary},
      service_unavailable: {
        "the analytics store is not reachable on this node",
        "application/json",
        ManagerSchemas.Error
      }
    ]

  def summary(conn, params) do
    with {:ok, window} <- window(params),
         {:ok, report} <- DeliveryReport.summary(Manager.tenant!(conn), window) do
      Manager.respond(conn, {:ok, report})
    else
      {:error, :unavailable} -> unavailable(conn)
      error -> Manager.respond(conn, error)
    end
  end

  operation :campaigns,
    summary: "Per-campaign fired-event counts",
    parameters: @window_params,
    responses: [
      ok: {"per-campaign delivery", "application/json", ManagerSchemas.DeliveryBreakdown},
      service_unavailable: {
        "the analytics store is not reachable on this node",
        "application/json",
        ManagerSchemas.Error
      }
    ]

  def campaigns(conn, params) do
    with {:ok, window} <- window(params),
         {:ok, rows} <- DeliveryReport.by_campaign(Manager.tenant!(conn), window) do
      Manager.respond(conn, {:ok, Enum.take(rows, limit(params))})
    else
      {:error, :unavailable} -> unavailable(conn)
      error -> Manager.respond(conn, error)
    end
  end

  operation :ads,
    summary: "Per-ad fired-event counts",
    parameters: @window_params,
    responses: [
      ok: {"per-ad delivery", "application/json", ManagerSchemas.DeliveryBreakdown},
      service_unavailable: {
        "the analytics store is not reachable on this node",
        "application/json",
        ManagerSchemas.Error
      }
    ]

  def ads(conn, params) do
    with {:ok, window} <- window(params),
         {:ok, rows} <- DeliveryReport.by_ad(Manager.tenant!(conn), window) do
      Manager.respond(conn, {:ok, Enum.take(rows, limit(params))})
    else
      {:error, :unavailable} -> unavailable(conn)
      error -> Manager.respond(conn, error)
    end
  end

  operation :series,
    summary: "Daily fired-event series, dense over the window",
    parameters: @window_params,
    responses: [
      ok: {"daily delivery series", "application/json", ManagerSchemas.DeliverySeries},
      service_unavailable: {
        "the analytics store is not reachable on this node",
        "application/json",
        ManagerSchemas.Error
      }
    ]

  def series(conn, params) do
    with {:ok, window} <- window(params),
         {:ok, rows} <- DeliveryReport.series(Manager.tenant!(conn), window) do
      Manager.respond(conn, {:ok, rows})
    else
      {:error, :unavailable} -> unavailable(conn)
      error -> Manager.respond(conn, error)
    end
  end

  # The analytics copy lives on the pixel path; a serving-only node has no
  # ClickHouse. A 503 names what is missing so the operator knows to run this
  # node as `all` — a 200 with zeroes would be a lie that reads as a delivery
  # outage.
  defp unavailable(conn) do
    conn
    |> put_resp_header("retry-after", "30")
    |> put_status(:service_unavailable)
    |> json(%{
      error:
        "the analytics store is not reachable on this node; delivery metrics need " <>
          "the pixel path's ClickHouse (run this node as MORA_RELEASE_MODE=all)"
    })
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
