defmodule Mora.ChRepo.SignalCxrType do
  @type_map %{
    impression: 0,
    click: 1,
    action: 2
  }

  def possible_values do
    "{" <>
      (@type_map
       |> Enum.map(fn {k, v} -> "#{k}: #{v}" end)
       |> Enum.join(", ")) <> "}"
  end

  def to_int(atom) when is_atom(atom), do: Map.fetch!(@type_map, atom)
  def to_int(str) when is_bitstring(str), do: Map.fetch!(@type_map, String.to_existing_atom(str))
  def to_atom(int), do: @type_map |> Enum.find(fn {_k, v} -> v == int end) |> elem(0)

  def to_str(int),
    do: @type_map |> Enum.find(fn {_k, v} -> v == int end) |> elem(0) |> Atom.to_string()
end
