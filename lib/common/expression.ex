defmodule Mora.Common.Expression do
  @moduledoc """
  Evaluates logical expressions like {:or, [{:and, [{fn_name, fn_params}, ...]}, ...]}
  against a context of functions. Each function should return a boolean.
  """

  @type expr ::
          {:and, [expr]}
          | {:or, [expr]}
          | {:not, [expr]}
          # represents {fn_name, fn_params}
          | {atom(), any()}

  @type context :: %{atom() => (any() -> boolean())}

  @spec eval(expr, context) :: boolean()
  def eval({:and, expressions}, context) do
    Enum.all?(expressions, &eval(&1, context))
  end

  def eval({:or, expressions}, context) do
    Enum.any?(expressions, &eval(&1, context))
  end

  def eval({:not, expression}, context) do
    not eval(expression, context)
  end

  def eval({fn_name, fn_params}, context) do
    case Map.fetch(context, fn_name) do
      {:ok, fun} when is_function(fun) ->
        case fn_params do
          args when is_list(args) -> apply(fun, args)
          # single argument
          arg -> fun.(arg)
        end

      _ ->
        raise ArgumentError, "Function #{inspect(fn_name)} not found or invalid in context"
    end
  end

  def eval(_, _context) do
    raise ArgumentError, "Invalid expression format"
  end

  def compile_fn_attrs({:and, expressions}, fn_name_to_attr) do
    Enum.reduce(expressions, MapSet.new(), fn expression, acc ->
      compile_fn_attrs(expression, fn_name_to_attr) |> MapSet.union(acc)
    end)
  end

  def compile_fn_attrs({:or, expressions}, fn_name_to_attr) do
    Enum.reduce(expressions, MapSet.new(), fn expression, acc ->
      compile_fn_attrs(expression, fn_name_to_attr) |> MapSet.union(acc)
    end)
  end

  def compile_fn_attrs({:not, expression}, fn_name_to_attr) do
    compile_fn_attrs(expression, fn_name_to_attr)
  end

  def compile_fn_attrs({fn_name, _fn_params}, fn_name_to_attr) do
    MapSet.new(fn_name_to_attr.(fn_name))
  end

  def compile_fn_names({:and, expressions}) do
    Enum.reduce(expressions, MapSet.new(), fn expression, acc ->
      compile_fn_names(expression) |> MapSet.union(acc)
    end)
  end

  def compile_fn_names({:or, expressions}) do
    Enum.reduce(expressions, MapSet.new(), fn expression, acc ->
      compile_fn_names(expression) |> MapSet.union(acc)
    end)
  end

  def compile_fn_names({:not, expression}) do
    compile_fn_names(expression)
  end

  def compile_fn_names({fn_name, _fn_params}) do
    MapSet.new([fn_name])
  end
end
