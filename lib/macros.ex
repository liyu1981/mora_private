defmodule Mora.Macros do
  defmacro stringify_map(map_ast) do
    map = Macro.expand(map_ast, __CALLER__)

    parts =
      map
      |> Enum.map(fn {k, v} -> "#{k}: #{v}" end)
      |> Enum.join(", ")

    quote do
      "{" <> unquote(parts) <> "}"
    end
  end
end
