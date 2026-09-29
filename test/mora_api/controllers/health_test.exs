defmodule MoraApi.Controllers.HealthTest do
  @moduledoc """
  Liveness and readiness.

  The distinction under test is the important one: a degraded optional dependency must
  not take a node out of rotation, but a missing required one must.
  """

  use MoraWeb.ConnCase

  alias Mora.Health

  test "liveness does not depend on anything external" do
    conn = get(build_conn(), "/api/health/live")

    assert conn.status == 200
    assert %{"status" => "ok", "service" => "mora"} = json_response(conn, 200)
  end

  test "readiness is 200 when the required dependencies are up" do
    conn = get(build_conn(), "/api/health/ready")

    assert conn.status == 200
    body = json_response(conn, 200)

    assert body["status"] == "ok"
    assert body["checks"]["postgres"]["status"] == "ok"
    assert body["checks"]["opensearch"]["status"] == "ok"
  end

  test "readiness reports optional dependencies without gating on them" do
    result = Health.ready()

    # ClickHouse and Redis are reported so an operator sees degradation, but the pixel
    # path and the frequency cap both fail soft, so they must not gate readiness
    assert Map.has_key?(result.checks, "clickhouse")
    assert Map.has_key?(result.checks, "redis")
    refute result.checks["clickhouse"].required
    refute result.checks["redis"].required
  end

  test "readiness is 503 when a required dependency is down" do
    assert Health.status_code(%{status: "degraded"}) == 503
    assert Health.status_code(%{status: "ok"}) == 200
  end

  test "a failing check is captured rather than raised" do
    result =
      Health.ready()
      |> Map.fetch!(:checks)
      |> Map.fetch!("postgres")

    assert result.status in ["ok", "error"]
    assert is_integer(result.duration_ms)
  end

  test "the probes need no credential" do
    # a bare conn, no authorization header: a probe cannot present a bearer token
    conn = build_conn()

    assert get(conn, "/api/health/live").status == 200
    assert get(conn, "/api/health/ready").status in [200, 503]
  end
end
