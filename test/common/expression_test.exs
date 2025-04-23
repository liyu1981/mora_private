defmodule Mora.Common.ExpressionTest do
  use ExUnit.Case, async: true

  alias Mora.Common.Expression

  test "good cases" do
    context = %{
      "fn_true" => fn -> true end,
      "fn_false" => fn -> false end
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

  test "function arity" do
    context = %{
      "fn_flip" => fn x ->
        if is_boolean(x) do
          !x
        else
          false
        end
      end
    }

    assert_raise BadArityError, fn -> Expression.eval({:or, [{"fn_flip", []}]}, context) end
    assert true == Expression.eval({:or, [{"fn_flip", [false]}]}, context)
    assert false == Expression.eval({:or, [{"fn_flip", [:test]}]}, context)
  end

  test "bad cases" do
    assert_raise ArgumentError, fn -> Expression.eval({"my_func", []}, %{}) end
  end
end
