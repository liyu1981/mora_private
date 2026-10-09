defmodule MoraApi.Plugs.RateLimit do
  @moduledoc """
  Per-publisher rate limiting for the public API.

  Scoped to the publisher rather than the IP: the callers here are servers and
  browsers behind shared infrastructure, so an IP limit would penalise unrelated
  advertisers behind one NAT. The publisher identity comes from the auth plug, which
  runs first in the pipeline.
  """

  import Plug.Conn

  alias Mora.RateLimit

  def init(opts), do: Keyword.put_new(opts, :limit, nil)

  def call(conn, opts) do
    case rate_limit_key(conn) do
      nil ->
        # unauthenticated: the auth plug will reject it, so there is nothing to limit
        conn

      key ->
        {limit, window} = resolve_limits(conn, opts)

        if RateLimit.allow?(key, limit, window) do
          conn
        else
          conn
          |> put_resp_header("retry-after", to_string(window))
          |> send_resp(429, "rate limit exceeded")
          |> halt()
        end
    end
  end

  # /api/event gets the generous pixel limit; /api/v1/ gets the manager bucket;
  # everything else gets the serve limit.
  defp resolve_limits(%{request_path: "/api/event"}, opts) do
    {Keyword.get(opts, :limit) || RateLimit.pixel_limit(), RateLimit.pixel_window_seconds()}
  end

  defp resolve_limits(%{request_path: path}, opts) do
    if String.starts_with?(path, "/api/v1/") do
      {Keyword.get(opts, :limit) || RateLimit.manage_limit(), RateLimit.manage_window_seconds()}
    else
      {Keyword.get(opts, :limit) || RateLimit.serve_limit(), RateLimit.serve_window_seconds()}
    end
  end

  defp rate_limit_key(conn) do
    case conn.assigns do
      %{mora_adp_id: adp_id} when is_binary(adp_id) -> "serve:#{adp_id}"
      _ -> nil
    end
  end
end
