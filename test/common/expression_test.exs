defmodule Mora.Common.ExpressionTest do
  use ExUnit.Case, async: true

  alias Mora.Common.Expression

  test "eval/2 good cases" do
    context = %{
      "fn_true" => fn -> true end,
      "fn_false" => fn -> false end
    }

    assert false == Expression.eval({:and, [{"fn_true", []}, {"fn_false", []}]}, context)
    assert true == Expression.eval({:or, [{"fn_true", []}, {"fn_false", []}]}, context)
    assert false == Expression.eval({:or, [{:and, [{"fn_true", []}, {"fn_false", []}]}]}, context)
    assert true == Expression.eval({:not, {"fn_false", []}}, context)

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

  test "eval/2 function arity" do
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

  test "eval/2 bad cases" do
    assert_raise ArgumentError, fn -> Expression.eval({"my_func", []}, %{}) end
  end

  test "compile_fn_attrs/2" do
    fn_name_to_attr = fn name ->
      case name do
        "fn_male" -> ["sex"]
        "fn_female" -> ["sex"]
        "fn_age" -> ["age"]
        _ -> []
      end
    end

    assert MapSet.new(["sex"]) == Expression.compile_fn_attrs({"fn_male", []}, fn_name_to_attr)

    assert MapSet.new(["sex", "age"]) ==
             Expression.compile_fn_attrs(
               {:and, [{"fn_male", []}, {"fn_age", [18, 25]}]},
               fn_name_to_attr
             )

    assert MapSet.new(["age", "sex"]) ==
             Expression.compile_fn_attrs(
               {:or,
                [
                  {:and, [{"fn_male", []}, {"fn_age", [18, 25]}]},
                  {:and, [{"fn_female", []}, {"fn_age", [25, 35]}]}
                ]},
               fn_name_to_attr
             )
  end

  test "compile_fn_names/1" do
    assert MapSet.new(["fn_male"]) == Expression.compile_fn_names({"fn_male", []})

    assert MapSet.new(["fn_male", "fn_age"]) ==
             Expression.compile_fn_names({:and, [{"fn_male", []}, {"fn_age", [18, 25]}]})

    assert MapSet.new(["fn_male", "fn_age", "fn_female"]) ==
             Expression.compile_fn_names(
               {:or,
                [
                  {:and, [{"fn_male", []}, {"fn_age", [18, 25]}]},
                  {:and, [{"fn_female", []}, {"fn_age", [25, 35]}]}
                ]}
             )
  end
end
