defmodule Mora.Fields.TypeEnum do
  defmacro defenum(enum_name, enum_mapping) do
    quote do
      defmodule unquote(enum_name) do
        @behaviour Ecto.Type

        def type, do: :integer

        @mapping unquote(enum_mapping)
        @values Map.keys(@mapping)
        @integer_values Map.values(@mapping)
        @reverse_mapping Map.new(Enum.map(unquote(enum_mapping), fn {k, v} -> {v, k} end))

        def cast(val) when is_atom(val) and val in @values, do: {:ok, val}

        def cast(val) when is_integer(val) and val in @integer_values,
          do: {:ok, Map.get(@reverse_mapping, val)}

        def cast(_), do: :error

        def cast!(val) do
          case cast(val) do
            {:ok, val} -> val
            :error -> raise ArgumentError, "Invalid value for enum: #{inspect(val)}"
          end
        end

        def load(val) when is_integer(val), do: {:ok, Map.get(@reverse_mapping, val)}
        def load(_), do: :error

        def load!(val) do
          case load(val) do
            {:ok, val} -> val
            :error -> raise ArgumentError, "Invalid value for enum: #{inspect(val)}"
          end
        end

        def dump(val) when is_atom(val), do: {:ok, Map.get(@mapping, val)}
        def dump(_), do: :error

        def dump!(val) do
          case dump(val) do
            {:ok, val} -> val
            :error -> raise ArgumentError, "Invalid value for enum: #{inspect(val)}"
          end
        end

        def embed_as(_format), do: :self

        def equal?(val1, val2) do
          cast!(val1) == cast!(val2)
        rescue
          ArgumentError -> false
        end

        def reverse_mapping, do: @reverse_mapping
        def values, do: @values
        def mapping, do: @mapping
      end
    end
  end
end
