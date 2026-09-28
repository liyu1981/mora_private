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

  @adp_id "adp_test"

  defp insert_user(attrs) do
    Repo.insert!(AdUser.changeset(%AdUser{}, Map.put(attrs, :adp_id, @adp_id)))
  end

  setup do
    insert_user(%{
      user_id: "u_match",
      age_min: 18,
      age_max: 24,
      gender: "male"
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
end
