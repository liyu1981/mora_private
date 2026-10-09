defmodule Mora.RateLimit do
  @moduledoc """
  Token-bucket rate limiting, backed by Redis.

  The two endpoints have very different exposure and so very different limits: the
  tracking pixel is unauthenticated-by-nature (a signed URL an `<img src>` can fire),
  so it needs a generous per-publisher ceiling to absorb normal traffic but still
  bound the damage a leaked signing key or a hostile page could do. The serve
  endpoint is the valuable one and gets a much tighter limit.

  Fails open. If Redis is unavailable the request is allowed: refusing to serve
  because a rate limiter is down would turn a Redis blip into a revenue outage, and
  the budget ledger is what actually protects money.
  """

  alias Mora.Redix

  @prefix "mora:ratelimit:"

  @doc "A token bucket allowing `limit` requests per `window_seconds`."
  def allow?(key, limit, window_seconds) when is_integer(limit) and limit > 0 do
    now = System.system_time(:second)
    redis_key = "#{@prefix}#{key}"
    # a fixed window keyed by its own start, so it expires on its own
    window_start = div(now, window_seconds) * window_seconds
    full_key = "#{redis_key}:#{window_start}"

    # INCR then EXPIRE only on the first hit of the window
    case Redix.command(["INCR", full_key]) do
      {:ok, count} ->
        if count == 1 do
          Redix.command(["EXPIRE", full_key, window_seconds + 1])
        end

        count <= limit

      _ ->
        true
    end
  rescue
    _ -> true
  end

  def allow?(_key, _limit, _window_seconds), do: true

  @doc "The serving endpoint's limit. Read from config, with a conservative default."
  def serve_limit do
    :mora
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:serve_limit, 1_000)
  end

  @doc "The serve window in seconds."
  def serve_window_seconds do
    :mora
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:serve_window_seconds, 1)
  end

  @doc "The pixel endpoint's limit: far higher, because a page fires several pixels."
  def pixel_limit do
    :mora
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:pixel_limit, 10_000)
  end

  @doc "The pixel window in seconds."
  def pixel_window_seconds do
    :mora
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:pixel_window_seconds, 1)
  end

  @doc """
  The ads-manager API's limit.

  Low-volume and high-value: an operator's UI and scripts, not a traffic path.
  Separate from the serve bucket so a manager script can never crowd out a
  publisher's ad requests on a shared node — and vice versa.
  """
  def manage_limit do
    :mora
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:manage_limit, 300)
  end

  @doc "The manager window in seconds. A minute, not a second: these are human-paced."
  def manage_window_seconds do
    :mora
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:manage_window_seconds, 60)
  end
end
