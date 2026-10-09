defmodule MoraWeb.Manager.Helpers do
  @moduledoc """
  Formatting for the manager UI: money, rates, and status badges.

  Kept apart from the LiveViews because the rules are subtle and shared: money is
  exact in micros and shown in major units to two places; a `nil` rate is an
  *undefined* rate (zero denominator) and renders as an em dash, never as "0%" —
  the distinction `Mora.Manager.Report` works to preserve must survive to the page
  or the chart will lie.
  """

  use MoraWeb, :html

  @doc "Micros → major units with two decimals, e.g. 12_500_000 → \"12.50\"."
  def money(nil), do: "—"

  def money(micros) when is_integer(micros) do
    :erlang.float_to_binary(Mora.Budget.to_amount(micros), decimals: 2)
  end

  def money(amount) when is_float(amount), do: :erlang.float_to_binary(amount, decimals: 2)

  @doc """
  A ratio → percentage string. `nil` (undefined, zero denominator) is an em dash,
  not 0%.
  """
  def pct(nil), do: "—"

  def pct(ratio) when is_float(ratio),
    do: :erlang.float_to_binary(ratio * 100, decimals: 2) <> "%"

  @doc "A per-unit rate (cpc/cpa) → money string, nil-safe."
  def rate(nil), do: "—"
  def rate(value) when is_float(value), do: money(value)

  @doc "Status string → badge classes."
  def status_classes("active"), do: "bg-emerald-50 text-emerald-800 ring-emerald-500"
  def status_classes("inactive"), do: "bg-amber-50 text-amber-800 ring-amber-500"
  def status_classes("archived"), do: "bg-zinc-100 text-zinc-600 ring-zinc-400"
  def status_classes(_other), do: "bg-zinc-100 text-zinc-600 ring-zinc-400"

  @doc """
  Chart geometry for the dashboard's daily-spend bars.

  Fixed 600×120 viewBox, 4px gap between bars. The height is relative to the
  largest day, so the chart reads as a shape rather than an axis exercise.
  """
  def bar_width(count) when count > 0, do: max(600 / count - 4, 2)
  def bar_width(_count), do: 0

  def bar_x(index, count), do: index * (600 / max(count, 1))

  def bar_height(_spend_micros, 0), do: 0
  def bar_height(spend_micros, max_spend), do: round(spend_micros / max_spend * 110)

  @doc "A status string as a small badge."
  attr :status, :string, required: true

  def status_badge(assigns) do
    ~H"""
    <span class={[
      "inline-block rounded-full px-2 py-0.5 text-xs font-medium ring-1 ring-inset",
      status_classes(@status)
    ]}>
      {@status}
    </span>
    """
  end

  @doc "A budget utilization bar: spent against cap, with the percentage."
  attr :spent_micros, :integer, required: true
  attr :cap_micros, :integer, required: true

  def utilization_bar(assigns) do
    fraction =
      if assigns.cap_micros > 0 do
        min(assigns.spent_micros / assigns.cap_micros, 1.0)
      else
        0.0
      end

    assigns = assign(assigns, width_pct: round(fraction * 100))

    ~H"""
    <div class="flex items-center gap-2">
      <div class="h-2 w-24 rounded-full bg-zinc-200">
        <div
          class="h-2 rounded-full bg-emerald-500"
          style={"width: #{@width_pct}%"}
        >
        </div>
      </div>
      <span class="text-xs text-zinc-500">{@width_pct}%</span>
    </div>
    """
  end
end
