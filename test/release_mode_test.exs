defmodule Mora.ReleaseModeTest do
  @moduledoc """
  Which role a node runs as.

  The split only matters if the roles are actually different, so these tests pin the
  two properties that depend on it: a role does not start what it does not need, and a
  route outside the role is refused rather than half-served.
  """

  use MoraWeb.ConnCase

  alias Mora.ReleaseMode

  setup do
    on_exit(fn -> Application.delete_env(:mora, :release_mode) end)
    :ok
  end

  defp mode(m) do
    Application.put_env(:mora, :release_mode, m)
    m
  end

  describe "role resolution" do
    test "defaults to all, so local development runs both paths" do
      Application.delete_env(:mora, :release_mode)

      assert ReleaseMode.mode() == "all"
      assert ReleaseMode.serving?() == true
      assert ReleaseMode.pixel?() == true
    end

    test "serving runs only the auction" do
      mode("serving")

      assert ReleaseMode.serving?() == true
      assert ReleaseMode.pixel?() == false
    end

    test "pixel runs only the tracking path" do
      mode("pixel")

      assert ReleaseMode.serving?() == false
      assert ReleaseMode.pixel?() == true
    end

    test "an unknown mode is refused and falls back rather than half-running" do
      mode("backyard")

      # leaving it unknown would silently disable whichever role the branch fell into
      assert ReleaseMode.validate!() == :ok
      assert ReleaseMode.mode() == "all"
      assert ReleaseMode.serving?() == true
      assert ReleaseMode.pixel?() == true
    end
  end

  describe "routes outside the role" do
    test "serving refuses the tracking pixel" do
      mode("serving")

      conn = get(build_conn(), "/api/event?target_id=t&type=0")
      assert conn.status == 404
      assert Jason.decode!(conn.resp_body)["mode"] == "serving"
    end

    test "pixel refuses ad serving" do
      mode("pixel")

      conn = post(build_conn(), "/api/ad_serve", %{})
      assert conn.status == 404
      assert Jason.decode!(conn.resp_body)["mode"] == "pixel"
    end

    test "pixel refuses the ads manager" do
      mode("pixel")

      # the manager needs OpenSearch for the write-through re-index, which a pixel
      # node does not run; a metrics read could work but the boundary is the role,
      # not a per-endpoint capability check
      conn = get(build_conn(), "/api/v1/campaigns")
      assert conn.status == 404
      assert Jason.decode!(conn.resp_body)["mode"] == "pixel"

      conn = get(build_conn(), "/api/v1/metrics/summary")
      assert conn.status == 404
    end

    test "a serving node offers the ads manager" do
      mode("serving")

      # unauthenticated, so refused by auth rather than by the scope plug — which
      # is the point: the route exists on this node
      assert get(build_conn(), "/api/v1/campaigns").status == 401
      assert get(build_conn(), "/api/v1/metrics/summary").status == 401
    end

    test "a combined node offers both routes" do
      mode("all")

      # neither request is authenticated, so both are refused by auth rather than by
      # the scope plug — which is the point: the route exists on this node
      assert get(build_conn(), "/api/event?target_id=t&type=0").status == 401
      assert post(build_conn(), "/api/ad_serve", %{}).status == 401
    end

    test "health probes answer in every role" do
      for m <- ["serving", "pixel", "all"] do
        mode(m)
        assert get(build_conn(), "/api/health/live").status == 200
        assert get(build_conn(), "/api/health/ready").status in [200, 503]
      end
    end

    test "the refusal is a 404, not a 500" do
      # a role mismatch is not an error in the request; it is a route this node does
      # not offer, and a 500 would alarm a client for its own configuration
      mode("serving")

      conn = get(build_conn(), "/api/event?target_id=t&type=0")
      assert conn.state == :sent
      assert conn.status == 404
    end
  end
end
