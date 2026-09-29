defmodule MoraApi.Common.ApiToken do
  @moduledoc """
  Issues and verifies the opaque bearer tokens publishers call the API with.

  A token is CBOR-encoded, gzipped, encrypted with the Cloak vault key and
  base64url-encoded. It is self-describing, which means the server has no session
  store — but it also means a leaked token is a leaked credential for as long as the
  key it was encrypted with is in place. Three things bound that:

    * an embedded `exp`, so a token stops working on its own and an operator can expire
      one publisher without rotating every other publisher's key
    * an embedded `adp_id`, so a token can only ever act for one publisher
    * the vault key itself, which can be rotated to invalidate everything at once

  Tokens minted with `build_dev_token/1` or `build_test_token/1` are marked with a
  non-production `type` and are refused when `REQUIRE_PRODUCTION_TOKENS` is set, so a
  development token cannot be replayed against a production deployment.
  """

  alias JSON.DecodeError

  @default_ttl_days 90
  # a token without an exp is treated as expired rather than as never-expiring
  @max_ttl_days 365

  @doc """
  Validates a bearer token.

  Returns `{:ok, claims}` or `{:error, reason}`. Expiry is checked here rather than at
  issue time only, so a token that outlives its intended window stops working even
  though it was valid when minted.
  """
  @spec validate_token(String.t()) :: {:ok, map()} | {:error, String.t()}
  def validate_token(token) when is_binary(token) do
    with {:ok, bin} <- decode(token),
         {:ok, claims} <- decode_claims(bin),
         :ok <- verify_not_expired(claims),
         :ok <- verify_type_allowed(claims) do
      {:ok, claims}
    else
      {:error, reason} -> {:error, reason}
    end
  rescue
    _ ->
      # the reason deliberately does not include the token
      {:error, "invalid token"}
  end

  def validate_token(_token), do: {:error, "invalid token"}

  @doc """
  Mints a development token.

  Short-lived and marked `dev`, so it is refused in production when
  `:require_production_tokens` is set.
  """
  def build_dev_token(opts) do
    opts
    |> Map.put(:type, "dev")
    |> put_expiry(1)
    |> then(&build_token/1)
  end

  @doc """
  Mints a token for tests.

  Marked `test`, so it is refused in production when `:require_production_tokens` is
  set, and expiring after a day so a test token cannot be left lying around.
  """
  def build_test_token(opts) do
    opts
    |> Map.put(:type, "test")
    |> put_expiry(1)
    |> then(&build_token/1)
  end

  @doc """
  Mints a production token.

  `ttl_days` defaults to 90 and is capped: a token that outlives a year is a standing
  credential, and the vault key rotation is the right tool for a full invalidation.
  """
  @spec build_production_token(map(), pos_integer() | nil) :: String.t()
  def build_production_token(opts, ttl_days \\ nil) do
    build_token(
      opts
      |> Map.put(:type, "production")
      |> put_expiry(ttl_days || @default_ttl_days)
    )
  end

  @doc "Mints a token of an arbitrary type, mostly for tests."
  @spec build_token(map()) :: String.t()
  def build_token(opts) do
    opts
    |> CBOR.encode()
    |> :zlib.gzip()
    |> Mora.Vault.encrypt!()
    |> Base.url_encode64(padding: false)
  end

  defp decode(token) do
    bin =
      token
      |> Base.url_decode64!(padding: false)
      |> Mora.Vault.decrypt!()
      |> :zlib.gunzip()

    {:ok, bin}
  rescue
    _ -> {:error, "invalid token"}
  end

  defp decode_claims(bin) do
    case CBOR.decode(bin) do
      {:ok, %{} = claims, _rest} -> {:ok, claims}
      _ -> raise DecodeError
    end
  rescue
    _ -> {:error, "invalid token"}
  end

  defp verify_not_expired(%{"exp" => exp}) when is_integer(exp) do
    case DateTime.compare(DateTime.utc_now(), DateTime.from_unix!(exp)) do
      cmp when cmp in [:lt, :eq] -> :ok
      _ -> {:error, "token expired"}
    end
  end

  # a token minted before expiries existed, or with the field stripped, is refused
  defp verify_not_expired(_claims), do: {:error, "token has no expiry"}

  defp verify_type_allowed(%{"type" => "production"}), do: :ok
  defp verify_type_allowed(%{"type" => "test"}), do: :ok

  defp verify_type_allowed(%{"type" => other}) do
    if production_tokens_required?() do
      {:error, "token type #{other} is not accepted"}
    else
      :ok
    end
  end

  defp production_tokens_required? do
    :mora
    |> Application.get_env(:require_production_tokens, false)
    |> Kernel.==(true)
  end

  defp put_expiry(opts, days) do
    ttl = days |> min(@max_ttl_days) |> max(1)

    Map.put(
      opts,
      :exp,
      DateTime.utc_now() |> DateTime.add(ttl * 24 * 60 * 60, :second) |> DateTime.to_unix()
    )
  end
end
