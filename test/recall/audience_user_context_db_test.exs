defmodule Mora.Recall.AudienceUserContextDbTest do
  @moduledoc """
  Exercises the audience context against a real database.

  The unit tests for this module mock `ContextQuery`, which hid two bugs that made
  *every* targeted ad fail against real data: Ecto's `map/2` inside `select` was given
  string field names, and `query_user_data/3` returned a bare map where the caller
  expected `{:ok, map}`. Keep this test free of mocks for that reason.
  """

  use Mora.DataCase

  alias Mora.Common.Expression
  alias Mora.Recall.AudienceUserContext
  alias Mora.Repo.AdUser
  alias Mora.Repo.AdUserSegment

  @adp_id "adp_test"

  defp insert_user(attrs) do
    Repo.insert!(AdUser.changeset(%AdUser{}, Map.put(attrs, :adp_id, @adp_id)))
  end

  setup do
    insert_user(%{
      user_id: "u_match",
      age_min: 18,
      age_max: 24,
      gender: "male",
      device_type: "mobile",
      os: "ios",
      browser: "safari",
      location: "US-CA-SF",
      language: "en"
    })

    insert_user(%{
      user_id: "u_nonmatch",
      age_min: 40,
      age_max: 49,
      gender: "female"
    })

    :ok
  end

  defp ctx(user_id, spec) do
    AudienceUserContext.gen_context(:audience_filter, @adp_id, user_id, "sid", spec)
  end

  test "a matching user satisfies the targeting expression" do
    spec = {:and, [{"male", []}, {"age_between", [18, 35]}]}

    assert Expression.eval({"male", []}, ctx("u_match", spec))
    assert Expression.eval({"age_between", [18, 35]}, ctx("u_match", spec))
    assert Expression.eval(spec, ctx("u_match", spec))
  end

  test "a non-matching user fails the targeting expression" do
    spec = {:and, [{"male", []}, {"age_between", [18, 35]}]}

    refute Expression.eval({"male", []}, ctx("u_nonmatch", spec))
    refute Expression.eval({"age_between", [18, 35]}, ctx("u_nonmatch", spec))
    refute Expression.eval(spec, ctx("u_nonmatch", spec))
  end

  test "an unknown user yields a context that fails every predicate" do
    spec = {:and, [{"male", []}]}

    refute Expression.eval({"male", []}, ctx("u_does_not_exist", spec))
  end

  test "attributes come back keyed by the strings the targeting functions read" do
    {:ok, data} =
      AudienceUserContext.ContextQuery.query_user_data(@adp_id, "u_match", [
        "gender",
        "age_min",
        "age_max"
      ])

    assert data == %{"gender" => "male", "age_min" => 18, "age_max" => 24}
  end

  test "generic attribute predicates match the real columns" do
    spec =
      {:and,
       [
         {"attribute_is", ["device_type", "mobile"]},
         {"attribute_in", ["os", ["ios", "android"]]},
         {"attribute_is", ["language", "en"]}
       ]}

    assert Expression.eval({"attribute_is", ["device_type", "mobile"]}, ctx("u_match", spec))
    assert Expression.eval({"attribute_in", ["os", ["ios", "android"]]}, ctx("u_match", spec))
    assert Expression.eval({"attribute_is", ["language", "en"]}, ctx("u_match", spec))
    refute Expression.eval({"attribute_is", ["device_type", "desktop"]}, ctx("u_match", spec))
    # an unknown user fails every predicate rather than matching everything
    refute Expression.eval({"attribute_is", ["device_type", "mobile"]}, ctx("u_ghost", spec))
  end

  test "location_within matches a hierarchical code at a segment boundary" do
    spec = {:and, [{"location_within", ["US-CA"]}]}

    assert Expression.eval({"location_within", ["US-CA"]}, ctx("u_match", spec))
    assert Expression.eval({"location_within", ["US"]}, ctx("u_match", spec))
    # "US-C" is a character prefix but not a segment of "US-CA-SF"
    refute Expression.eval({"location_within", ["US-C"]}, ctx("u_match", spec))
    refute Expression.eval({"location_within", ["US-NY"]}, ctx("u_match", spec))
  end

  test "in_segment matches a live membership and ignores an absent or expired one" do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    Repo.insert!(%AdUserSegment{
      adp_id: @adp_id,
      user_id: "u_match",
      segment_id: "high_value",
      inserted_at: now,
      updated_at: now
    })

    Repo.insert!(%AdUserSegment{
      adp_id: @adp_id,
      user_id: "u_match",
      segment_id: "lapsed",
      expires_at:
        DateTime.utc_now() |> DateTime.add(-3600, :second) |> DateTime.truncate(:second),
      inserted_at: now,
      updated_at: now
    })

    spec = {:and, [{"in_segment", ["high_value"]}]}

    assert Expression.eval({"in_segment", ["high_value"]}, ctx("u_match", spec))
    refute Expression.eval({"in_segment", ["other"]}, ctx("u_match", spec))
    # an expired membership is not live
    refute Expression.eval({"in_segment", ["lapsed"]}, ctx("u_match", spec))
    # a user with no memberships matches no segment
    refute Expression.eval({"in_segment", ["high_value"]}, ctx("u_nonmatch", spec))
  end
end
