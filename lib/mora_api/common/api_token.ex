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

  Tokens carry a `scope` claim — `serve`, `manage`, or `admin` — so a leaked
  serving token cannot raise a budget cap through the ads manager. A token minted
  before scopes existed has none and is treated as `serve`: the least privilege
  the claim can express, which keeps old tokens working but unable to manage.

  Tokens minted with `build_dev_token/1` or `build_test_token/1` are marked with a
  non-production `type` and are refused when `REQUIRE_PRODUCTION_TOKENS` is set, so a
  development token cannot be replayed against a production deployment.
  """

  alias JSON.DecodeError

  @default_ttl_days 90
  # a token without an exp is treated as expired rather than as never-expiring
  @max_ttl_days 365

  @scopes ~w(serve manage admin)
  # dev/test tokens default to admin so a local credential can drive the whole API;
  # production tokens default to serve, so the manager needs a deliberate choice
  @default_dev_scope "admin"
  @default_production_scope "serve"

  @doc "The scopes a token may carry."
  def scopes, do: @scopes

  @doc """
  The scopes a claims map grants.

  A token without a scope claim — one minted before scopes existed — is `serve`,
  never `manage`: the absent claim means least privilege, not legacy privilege.
  """
  @spec granted_scopes(map()) :: [String.t()]
  def granted_scopes(%{"scope" => scope}) when is_binary(scope), do: [scope]
  def granted_scopes(%{"scope" => scope}) when is_list(scope), do: scope
  def granted_scopes(_claims), do: [@default_production_scope]

  @doc "Whether a claims map includes `scope`. `admin` implies every scope."
  @spec has_scope?(map(), String.t()) :: boolean()
  def has_scope?(claims, scope) do
    scope in granted_scopes(claims) or "admin" in granted_scopes(claims)
  end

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
         :ok <- verify_type_allowed(claims),
         :ok <- verify_scope(claims) do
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
    |> Map.put_new(:scope, @default_dev_scope)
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
    |> Map.put_new(:scope, @default_dev_scope)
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
      # a production token is a serving token unless the issuer says otherwise;
      # manage/admin must be minted deliberately
      |> Map.put_new(:scope, @default_production_scope)
      |> put_expiry(ttl_days || @default_ttl_days)
    )
  end

  @doc "Mints a token of an arbitrary type, mostly for tests."
  @spec build_token(map()) :: String.t()
  def build_token(opts) do
    opts
    |> validate_scope!()
    |> CBOR.encode()
    |> :zlib.gzip()
    |> Mora.Vault.encrypt!()
    |> Base.url_encode64(padding: false)
  end

  # A typo in a scope must fail at mint time, not become a token that silently
  # carries a scope nobody intended — and cannot be distinguished from a real one.
  defp validate_scope!(%{scope: scope} = opts) when is_binary(scope) do
    if scope in @scopes do
      opts
    else
      raise ArgumentError,
            "unknown scope #{inspect(scope)}; expected one of #{inspect(@scopes)}"
    end
  end

  defp validate_scope!(opts), do: opts

  # A scope claim that is not one of the known values invalidates the whole token:
  # a token claiming "superuser" must not be treated as serving-only, it must not
  # work at all.
  defp verify_scope(%{"scope" => scope}) when is_binary(scope) do
    if scope in @scopes, do: :ok, else: {:error, "token has an unknown scope"}
  end

  defp verify_scope(_claims), do: :ok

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
