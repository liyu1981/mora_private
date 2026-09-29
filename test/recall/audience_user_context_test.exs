defmodule Mora.Recall.AudienceUserContextTest do
  use ExUnit.Case

  import Mock

  alias Mora.Recall.AudienceUserContext
  alias Mora.Common.Expression

  test "gen_context" do
    with_mock(AudienceUserContext.ContextQuery, [:passthrough],
      query_user_data: fn _, _, _ ->
        {:ok, %{"gender" => "male", "age_min" => 20, "age_max" => 20}}
      end,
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
      # outside the requested range
      assert false == Expression.eval({"age_between", [30, 40]}, ctx)
    end

    with_mock(AudienceUserContext.ContextQuery, [:passthrough],
      query_user_data: fn _, _, _ -> {:ok, %{"gender" => "male"}} end,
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

  test "user_fns only references real ad_users columns" do
    attrs =
      AudienceUserContext.user_fns()
      |> Enum.flat_map(fn {_name, {_fun, attrs}} -> attrs end)
      |> Enum.uniq()

    # these are the columns the compiled attribute list is turned into a SQL select
    assert Enum.all?(attrs, &(&1 in ~w(gender age_min age_max)))
  end

  test "age_between matches on overlap" do
    {fun, _attrs} = AudienceUserContext.user_fns()["age_between"]

    # the target range is half-open, [from, to)
    # a range bucket like 25-34 overlaps 18-30
    assert fun.(%{"age_min" => 25, "age_max" => 34}, 18, 30)
    assert fun.(%{"age_min" => 18, "age_max" => 24}, 18, 25)
    # the user's minimum sits exactly on the exclusive upper bound, so no overlap
    refute fun.(%{"age_min" => 25, "age_max" => 34}, 18, 25)
    # no overlap
    refute fun.(%{"age_min" => 40, "age_max" => 50}, 18, 25)
    # unknown age fails closed
    refute fun.(%{}, 18, 25)
    refute fun.(%{"age_min" => 20}, 18, 25)
  end
end
