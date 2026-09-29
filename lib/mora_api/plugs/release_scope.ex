defmodule MoraApi.Plugs.ReleaseScope do
  @moduledoc """
  Refuses routes that do not belong to this node's role.

  A `serving` node runs the auction, a `pixel` node runs the tracking endpoint. Without
  this, a serving node would happily accept tracking events and queue them to a Kafka it
  has no consumer for, and a pixel node would accept ad requests it cannot recall for.
  Both are silent nonsense, so they are a 404 rather than a 500.

  Health probes and the OpenAPI document are always allowed: a load balancer has to be
  able to reach them in either role.
  """

  import Plug.Conn

  alias Mora.ReleaseMode

  @serving_paths ["/api/ad_serve", "/api/hello"]
  @pixel_paths ["/api/event"]

  def init(opts), do: opts

  def call(conn, _opts) do
    path = conn.request_path

    cond do
      always_allowed?(path) ->
        conn

      serving_path?(path) and ReleaseMode.serving?() ->
        conn

      pixel_path?(path) and ReleaseMode.pixel?() ->
        conn

      true ->
        body =
          Jason.encode!(%{error: "not available in this release mode", mode: ReleaseMode.mode()})

        conn
        |> put_resp_content_type("application/json")
        |> send_resp(:not_found, body)
        |> halt()
    end
  end

  defp always_allowed?(path) do
    path in ["/api/health/live", "/api/health/ready", "/api/spec/openapi"]
  end

  defp serving_path?(path), do: path in @serving_paths
  defp pixel_path?(path), do: path in @pixel_paths
end
