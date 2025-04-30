defmodule MoraApi.Common.ApiTokenTest do
  use ExUnit.Case

  alias MoraApi.Common.ApiToken

  test "normal cases" do
    t = ApiToken.build_dev_token(%{adp_id: "adp1", source_id: "pixel1"})

    assert {:ok, %{"adp_id" => "adp1", "source_id" => "pixel1", "type" => "dev"}} =
             ApiToken.validate_token(t)

    t = ApiToken.build_test_token(%{adp_id: "adp1", source_id: "pixel1"})

    assert {:ok, %{"adp_id" => "adp1", "source_id" => "pixel1", "type" => "test"}} =
             ApiToken.validate_token(t)
  end

  test "invalid cases" do
    assert {:error, m} = ApiToken.validate_token("just_for_test")
    assert m =~ "invalid token"
  end
end
