defmodule Mora.Budget.Money do
  @moduledoc """
  Currency conversion for the spend ledger.

  Money is stored as integer micros (1/1_000_000 of the currency unit). The auction
  computes in floats, and repeatedly adding fractional CPM amounts in float drifts, so
  the conversion happens once at the boundary and never again.

  Three defects lived in this logic before it had a home, which is why it does now:
  `sum/1` over a `bigint` returns a `Decimal` that silently coerced to 0, truncation
  turned a sub-micros bid into a free one, and a float sum over a long day lost whole
  micros. All three are pinned by `test/budget/money_test.exs`.
  """

  @micros_per_unit 1_000_000

  @doc "Micros in one currency unit."
  def micros_per_unit, do: @micros_per_unit

  @doc """
  Converts a currency amount in the major unit into integer micros.

  Rounds rather than truncates, so a 0.0000005 bid becomes 1 micro instead of being
  truncated away to a free impression.
  """
  @spec to_micros(float() | integer()) :: integer()
  def to_micros(amount) when is_integer(amount), do: amount * @micros_per_unit

  def to_micros(amount) when is_float(amount), do: round(amount * @micros_per_unit)

  def to_micros(_amount), do: 0

  @doc """
  Converts micros back to the major unit.

  Accepts a `Decimal` because `sum/1` over a `bigint` returns one; coercing it to
  0.0 would understate every spend.
  """
  @spec to_amount(integer() | Decimal.t() | float() | nil) :: float()
  def to_amount(%Decimal{} = micros), do: Decimal.to_float(micros) / @micros_per_unit
  def to_amount(micros) when is_integer(micros), do: micros / @micros_per_unit
  def to_amount(micros) when is_float(micros), do: micros / @micros_per_unit
  def to_amount(_micros), do: 0.0

  @doc """
  Coerces a summed micros value to an integer.

  `sum/1` returns a `Decimal`, which cannot be cast into an integer column, so every
  aggregate read goes through here.
  """
  @spec to_micros_int(integer() | Decimal.t() | nil) :: integer()
  def to_micros_int(%Decimal{} = micros), do: Decimal.to_integer(micros)
  def to_micros_int(micros) when is_integer(micros), do: micros
  def to_micros_int(_micros), do: 0
end
