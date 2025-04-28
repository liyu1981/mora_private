defmodule Mora.Common.TokenTest do
  use ExUnit.Case

  alias Mora.Common.Token

  test "normal cases" do
    t = Token.build_dev_token(%{adp_id: "adp1", source_id: "pixel1"})

    assert {:ok, %{"adp_id" => "adp1", "source_id" => "pixel1", "type" => "dev"}} =
             Token.validate_token(t)

    t = Token.build_test_token(%{adp_id: "adp1", source_id: "pixel1"})

    assert {:ok, %{"adp_id" => "adp1", "source_id" => "pixel1", "type" => "test"}} =
             Token.validate_token(t)
  end

  test "invalid cases" do
    assert {:error, m} = Token.validate_token("just_for_test")
    assert m =~ "invalid token"
  end
end
