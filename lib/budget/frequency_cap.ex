defmodule Mora.Budget.FrequencyCap do
  @moduledoc """
  Per-user impression caps, backed by Redis.

  A sliding window per (publisher, ad, user) held in a sorted set: firing an
  impression records a timestamped member, and a cap check trims the window and
  counts what is left. Redis is the right store here because the check is on the hot
  path of every serve and must not touch Postgres.

  The cap is best effort. A Redis failure returns "under the cap" rather than
  suppressing a serve, because refusing to serve is worse than occasionally
  over-delivering; the authoritative budget ledger is what actually prevents
  overspend.
  """

  alias Mora.Redix

  @prefix "mora:cap:"
  @default_impression_cap 3
  @default_window_seconds 86_400

  @doc "The key for a user's window against one ad."
  @spec key(String.t(), String.t(), String.t()) :: String.t()
  def key(adp_id, ad_ad_id, user_id), do: "#{@prefix}#{adp_id}:#{ad_ad_id}:#{user_id}"

  @doc "How many times one user may be shown one ad inside the window."
  def impression_cap do
    :mora
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:impression_cap, @default_impression_cap)
  end

  @doc "The sliding window length in seconds."
  def window_seconds do
    :mora
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:window_seconds, @default_window_seconds)
  end

  @doc """
  Whether this ad has already been shown to this user too many times.

  A missing user or session means the request cannot be attributed, so the cap does
  not apply: capping on a shared device would suppress ads for everyone behind it.
  """
  @spec reached?(String.t() | nil, String.t() | nil, any()) :: boolean()
  def reached?(_adp_id, _ad_ad_id, nil), do: false
  def reached?(_adp_id, nil, _user_id), do: false

  def reached?(adp_id, ad_ad_id, user_id),
    do: count(adp_id, ad_ad_id, user_id) >= impression_cap()

  @doc "How many times this ad has been shown to this user inside the window."
  @spec count(String.t(), String.t(), String.t()) :: non_neg_integer()
  def count(adp_id, ad_ad_id, user_id) do
    redis_key = key(adp_id, ad_ad_id, user_id)
    now = now_seconds()
    cutoff = now - window_seconds()

    # drop entries that have aged out, then count what remains
    with {:ok, _} <- Redix.command(["ZREMRANGEBYSCORE", redis_key, "-inf", to_string(cutoff)]),
         {:ok, count} <- Redix.command(["ZCARD", redis_key]) do
      # Redix decodes integer replies as integers, not binaries
      to_count(count)
    else
      _ -> 0
    end
  rescue
    _ -> 0
  end

  defp to_count(count) when is_integer(count), do: max(count, 0)
  defp to_count(count) when is_binary(count), do: String.to_integer(count)

  defp to_count(_count), do: 0

  @doc "Records an impression against this user's window."
  @spec record_impression(String.t(), String.t(), String.t()) :: :ok
  def record_impression(adp_id, ad_ad_id, user_id) do
    redis_key = key(adp_id, ad_ad_id, user_id)
    now = now_seconds()

    Redix.command([
      "ZADD",
      redis_key,
      to_string(now),
      "#{now}-#{System.unique_integer([:positive])}"
    ])

    # bound the key's memory to the window itself
    Redix.command(["EXPIRE", redis_key, to_string(window_seconds())])
    :ok
  rescue
    _ -> :ok
  end

  @doc "Clears a user's window, e.g. when an advertiser changes the cap."
  @spec reset(String.t(), String.t(), String.t()) :: :ok
  def reset(adp_id, ad_ad_id, user_id) do
    Redix.del(key(adp_id, ad_ad_id, user_id))
    :ok
  end

  defp now_seconds, do: System.system_time(:second)
end
