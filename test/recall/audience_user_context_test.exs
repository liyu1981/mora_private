defmodule Mora.Recall.AudienceUserContextTest do
  use ExUnit.Case

  import Mock

  alias Mora.Recall.AudienceUserContext
  alias Mora.Common.Expression

  test "gen_context" do
    with_mock(AudienceUserContext.ContextQuery, [:passthrough],
      query_user_data: fn _, _, _ -> {:ok, %{"gender" => :male, "age" => 20}} end,
      query_session_data: fn _, _, _ -> {:ok, %{}} end
    ) do
      ctx =
        AudienceUserContext.gen_context(
          :audience_filter,
          "adp_id",
          "uid1",
          "sid1",
          {:and, [{"male", []}, {"age_between", [18, 25]}]}
        )

      assert true == Expression.eval({"male", []}, ctx)
      assert true == Expression.eval({"age_between", [18, 25]}, ctx)
    end

    with_mock(AudienceUserContext.ContextQuery, [:passthrough],
      query_user_data: fn _, _, _ -> {:ok, %{"gender" => :male}} end,
      query_session_data: fn _, _, _ -> {:ok, %{}} end
    ) do
      ctx =
        AudienceUserContext.gen_context(
          :audience_filter,
          "adp_id",
          "uid1",
          "sid1",
          {:and, [{"male", []}, {"age_between", [18, 25]}]}
        )

      assert true == Expression.eval({"male", []}, ctx)
      # without age attr should just fail it
      assert false == Expression.eval({"age_between", [18, 25]}, ctx)
    end
  end
end
