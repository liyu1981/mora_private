defmodule Mora.Idempotency do
  @moduledoc """
  Guards against serving the same ad request twice.

  A publisher or SDK retrying a request must not run a second auction for it, and
  must not be charged twice. Each request carries a key (derived from the caller
  supplied `request_id`, or from a fingerprint of the request) and the first result
  wins: a repeat within the retention window returns the stored response, and an
  in-flight request is told to wait rather than duplicated.

  State lives in Redis with a TTL, so this is a best-effort guard rather than a
  durable one — a Redis flush will let a duplicate through, which is why the budget
  ledger in Phase 2 is the real defence against double spending.
  """

  alias Mora.Redix

  @prefix "mora:idempotency:"
  @default_ttl_seconds 300

  @typedoc "Outcome of a claim on a request key."
  @type token :: String.t()

  @type claim ::
          {:fresh, token()}
          | {:replay, map()}
          | {:in_flight, String.t()}

  @doc "The Redis key for a request key."
  @spec key(String.t()) :: String.t()
  def key(request_key), do: "#{@prefix}#{request_key}"

  @doc "The retention window in seconds."
  def ttl_seconds, do: Application.get_env(:mora, :idempotency_ttl_seconds, @default_ttl_seconds)

  @doc """
  Claims `request_key` for this request.

  Returns `{:fresh, token}` for the first caller, `{:replay, response}` for a repeat
  of a completed request, and `{:in_flight, retry_after}` when an identical request is
  still running.
  """
  @spec claim(String.t(), non_neg_integer()) :: claim()
  def claim(request_key, ttl_seconds \\ nil) do
    ttl = ttl_seconds || ttl_seconds()
    redis_key = key(request_key)
    token = generate_token()

    # SET NX: only the first caller wins the lock
    case Redix.command(["SET", redis_key, token, "NX", "EX", Integer.to_string(ttl)]) do
      {:ok, "OK"} ->
        {:fresh, token}

      {:ok, nil} ->
        case Redix.get(redis_key) do
          # someone else finished and stored their response
          {:ok, stored} -> replay_or_in_flight(stored)
          # the key is gone again; treat as fresh rather than failing the request
          {:error, _} -> {:fresh, token}
        end

      {:error, _reason} ->
        # Redis trouble must not take the ad server down with it
        {:fresh, token}
    end
  end

  @doc "Stores the response for `request_key`, under the claim `token`."
  @spec complete(String.t(), String.t(), term(), non_neg_integer()) :: :ok
  def complete(request_key, token, response, ttl_seconds \\ nil) do
    ttl = ttl_seconds || ttl_seconds()
    redis_key = key(request_key)
    payload = Jason.encode!(%{t: token, r: response})

    Redix.command(["SET", redis_key, payload, "EX", Integer.to_string(ttl)])
    :ok
  end

  @doc "Releases a claim without storing a response, so a failed request can be retried."
  @spec release(String.t(), String.t()) :: :ok
  def release(request_key, token) do
    # only release our own claim: the stored value is either a bare token (a claim in
    # progress) or a JSON envelope carrying the token alongside a stored response
    case Mora.Redix.get(key(request_key)) do
      {:ok, stored} ->
        if ours?(stored, token) do
          Mora.Redix.del(key(request_key))
        end

        :ok

      {:error, _} ->
        :ok
    end
  end

  defp ours?(stored, token) do
    case Jason.decode(stored) do
      {:ok, %{"t" => ^token}} -> true
      _ -> stored == token
    end
  end

  @doc """
  The idempotency key for a request.

  Prefers an explicit `request_id` from the caller. Otherwise fingerprints the parts
  that make two requests the same — including the recall spec, so two genuinely
  different requests in one session are not mistaken for retries of each other.
  """
  @spec request_key(map()) :: String.t()
  def request_key(%{request_id: request_id}) when is_binary(request_id) and request_id != "" do
    request_id
  end

  def request_key(pipeline) do
    [
      Map.get(pipeline, :adp_id),
      Map.get(pipeline, :user_id),
      Map.get(pipeline, :session_id),
      Map.get(pipeline, :objective),
      Map.get(pipeline, :auction_type),
      inspect(Map.get(pipeline, :recall)),
      inspect(Map.get(pipeline, :slots))
    ]
    |> Enum.map_join("|", &to_string/1)
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.url_encode64(padding: false)
  end

  # a stored entry is a completed response; a bare token means the request is still
  # running
  defp replay_or_in_flight(stored) do
    case Jason.decode(stored) do
      {:ok, %{"r" => response}} -> {:replay, response}
      _ -> {:in_flight, "1"}
    end
  end

  defp generate_token, do: Nanoid.generate()
end
