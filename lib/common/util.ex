defmodule Mora.Common.Util do
  def ensure(fun, retries \\ 5, interval \\ 50) do
    case fun.() do
      :ok ->
        :ok

      _ when retries > 0 ->
        Process.sleep(interval)
        ensure(fun, retries - 1, interval)

      _ ->
        raise "Expected condition was not met in time"
    end
  end

  @doc """
  Ensures the `:name` key in opts follows the rules:
    1. If `:name` is missing, use `default`.
    2. If `:name` is nil, remove it.
    3. If `:name` is present and not nil, keep it.
  """
  defmacro handle_name_properly(opts_ast) do
    caller_module = __CALLER__.module

    quote do
      case Keyword.fetch(unquote(opts_ast), :name) do
        :error -> Keyword.put(unquote(opts_ast), :name, unquote(caller_module))
        {:ok, nil} -> Keyword.delete(unquote(opts_ast), :name)
        {:ok, _} -> unquote(opts_ast)
      end
    end
  end
end
