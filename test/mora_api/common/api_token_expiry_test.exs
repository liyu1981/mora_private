defmodule MoraApi.Common.ApiTokenExpiryTest do
  @moduledoc """
  Token expiry.

  A token is a standing credential, so it has to stop working on its own. These tests
  pin that an expired token is refused, that a token without an expiry is refused
  rather than treated as never-expiring, and that a non-production token can be barred
  from a production deployment.
  """

  use ExUnit.Case

  alias MoraApi.Common.ApiToken

  @adp_id "adp_token"
  @source_id "src"

  setup do
    on_exit(fn -> Application.delete_env(:mora, :require_production_tokens) end)
    :ok
  end

  defp claims(token), do: ApiToken.validate_token(token)

  test "a fresh production token is accepted" do
    token = ApiToken.build_production_token(%{adp_id: @adp_id, source_id: @source_id})

    assert {:ok, claims} = claims(token)
    assert claims["adp_id"] == @adp_id
    assert claims["source_id"] == @source_id
    assert is_integer(claims["exp"])
  end

  test "an expired token is refused" do
    # a ttl of zero days is clamped to one, so build the expired claim directly
    past = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.to_unix()
    token = ApiToken.build_token(%{adp_id: @adp_id, source_id: @source_id, exp: past})

    assert {:error, "token expired"} = claims(token)
  end

  test "a token with no expiry is refused rather than treated as never-expiring" do
    token = ApiToken.build_token(%{adp_id: @adp_id, source_id: @source_id, type: "production"})

    assert {:error, "token has no expiry"} = claims(token)
  end

  test "the ttl is capped so no token outlives a year" do
    token = ApiToken.build_production_token(%{adp_id: @adp_id, source_id: @source_id}, 3650)
    {:ok, claims} = claims(token)

    now = DateTime.utc_now() |> DateTime.to_unix()
    years = (claims["exp"] - now) / (365 * 24 * 3600)
    assert years <= 1.05
    assert years >= 0.9
  end

  test "dev and test tokens carry an expiry too" do
    for builder <- [&ApiToken.build_dev_token/1, &ApiToken.build_test_token/1] do
      token = builder.(%{adp_id: @adp_id, source_id: @source_id})

      assert {:ok, claims} = claims(token)
      assert is_integer(claims["exp"])
    end
  end

  test "a non-production token is barred when production tokens are required" do
    Application.put_env(:mora, :require_production_tokens, true)

    token = ApiToken.build_dev_token(%{adp_id: @adp_id, source_id: @source_id})
    assert {:error, reason} = claims(token)
    assert reason =~ "not accepted"
  end

  test "a production token is unaffected by that switch" do
    Application.put_env(:mora, :require_production_tokens, true)

    token = ApiToken.build_production_token(%{adp_id: @adp_id, source_id: @source_id})
    assert {:ok, _} = claims(token)
  end

  test "a dev token is still accepted in development" do
    token = ApiToken.build_dev_token(%{adp_id: @adp_id, source_id: @source_id})
    assert {:ok, _} = claims(token)
  end

  test "a malformed token is refused without echoing it back" do
    assert {:error, "invalid token"} = claims("not-a-token")
    assert {:error, "invalid token"} = claims("")
  end
end
