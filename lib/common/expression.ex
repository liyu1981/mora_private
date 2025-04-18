defmodule Mora.Common.Expression do
  @moduledoc """
  Evaluates logical expressions like {:or, [{:and, [{fn_name, fn_params}, ...]}, ...]}
  against a context of functions. Each function should return a boolean.
  """

  @type expr ::
          {:and, [expr]}
          | {:or, [expr]}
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

  def eval({fn_name, fn_params}, context) do
    case Map.fetch(context, fn_name) do
      {:ok, fun} when is_function(fun, 1) ->
        fun.(fn_params)

      _ ->
        raise ArgumentError, "Function #{inspect(fn_name)} not found or invalid in context"
    end
  end

  def eval(_, _context) do
    raise ArgumentError, "Invalid expression format"
  end
end
