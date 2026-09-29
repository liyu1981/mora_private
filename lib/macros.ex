defmodule Mora.Macros do
  defmacro stringify_map(map_ast) do
    map = Macro.expand(map_ast, __CALLER__)

    parts = Enum.map_join(map, ", ", fn {k, v} -> "#{k}: #{v}" end)

    quote do
      "{" <> unquote(parts) <> "}"
    end
  end
end
