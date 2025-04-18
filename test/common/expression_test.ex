defmodule Mora.Common.ExpressionTest do
  use ExUnit.Case, async: true

  alias Mora.Common.Expression

  test "good cases" do
    context = %{
      "fn_true" => fn _ -> true end,
      "fn_false" => fn _ -> false end
    }

    assert false == Expression.eval({:and, [{"fn_true", []}, {"fn_false", []}]}, context)
    assert true == Expression.eval({:or, [{"fn_true", []}, {"fn_false", []}]}, context)
    assert false == Expression.eval({:or, [{:and, [{"fn_true", []}, {"fn_false", []}]}]}, context)

    assert true ==
             Expression.eval(
               {:or,
                [
                  {:and, [{"fn_true", []}, {"fn_true", []}]},
                  {:or, [{"fn_true", []}, {"fn_true", []}]}
                ]},
               context
             )
  end

  test "bad cases" do
    assert_raise ArgumentError, fn -> Expression.eval({"my_func", []}, %{}) end
  end
end
