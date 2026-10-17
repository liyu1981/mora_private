defmodule Mora.Recall.AudienceUserContextTest do
  use ExUnit.Case

  import Mock

  alias Mora.Common.Expression
  alias Mora.Recall.AudienceUserContext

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

    # these are the columns the compiled attribute list is turned into a SQL select;
    # `in_segment` contributes none because membership is a separate table
    assert Enum.all?(attrs, &(&1 in AudienceUserContext.targetable_attrs()))
  end

  test "generic attribute predicates match by string value" do
    with_mock(AudienceUserContext.ContextQuery, [:passthrough],
      query_user_data: fn _, _, _ ->
        {:ok,
         %{
           "device_type" => "mobile",
           "os" => "ios",
           "location" => "US-CA-SF",
           "language" => "en"
         }}
      end,
      query_session_data: fn _, _, _ -> {:ok, %{}} end
    ) do
      ctx =
        AudienceUserContext.gen_context(
          :audience_filter,
          "adp_id",
          "uid1",
          "sid1",
          {:and,
           [
             {"attribute_is", ["device_type", "mobile"]},
             {"attribute_in", ["os", ["ios", "android"]]},
             {"location_within", ["US-CA"]}
           ]}
        )

      assert Expression.eval({"attribute_is", ["device_type", "mobile"]}, ctx)
      assert Expression.eval({"attribute_in", ["os", ["ios", "android"]]}, ctx)
      assert Expression.eval({"location_within", ["US-CA"]}, ctx)
      refute Expression.eval({"attribute_is", ["device_type", "desktop"]}, ctx)
      # the location boundary is a segment separator, not a character prefix
      refute Expression.eval({"location_within", ["US-C"]}, ctx)
      refute Expression.eval({"location_within", ["US-NY"]}, ctx)
    end
  end

  test "in_segment reads the membership the context carries" do
    with_mock(AudienceUserContext.ContextQuery, [:passthrough],
      query_user_data: fn _, _, _ -> {:ok, %{}} end,
      query_session_data: fn _, _, _ -> {:ok, %{}} end,
      query_segments: fn _, _ -> MapSet.new(["high_value"]) end
    ) do
      ctx =
        AudienceUserContext.gen_context(
          :audience_filter,
          "adp_id",
          "uid1",
          "sid1",
          {:and, [{"in_segment", ["high_value"]}]}
        )

      assert Expression.eval({"in_segment", ["high_value"]}, ctx)
      refute Expression.eval({"in_segment", ["other"]}, ctx)
    end
  end

  test "validate/1 accepts known functions and rejects unknown ones" do
    assert :ok = AudienceUserContext.validate(:all)
    assert :ok = AudienceUserContext.validate({:and, [{"male", []}, {"age_between", [18, 25]}]})

    assert :ok =
             AudienceUserContext.validate({:and, [{"attribute_is", ["device_type", "mobile"]}]})

    assert :ok = AudienceUserContext.validate({:and, [{"in_segment", ["x"]}]})

    assert {:error, message} = AudienceUserContext.validate({:and, [{"nope", []}]})
    assert message =~ "unknown targeting function"

    assert {:error, message} =
             AudienceUserContext.validate({:and, [{"attribute_is", ["shoe_size", "42"]}]})

    assert message =~ "unknown targeting attribute"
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
