defmodule Mora.Bidding.Pacing do
  @moduledoc """
  Scales a bid so a campaign spends its budget evenly across its flight.

  The multiplier is `expected_spent / actual_spent`. That ratio is only useful in the
  middle of a flight:

    * with nothing spent yet it is a division by zero, which is why the floor below
      exists
    * once the expected spend is far ahead of the actual, the ratio explodes and a
      single impression can cost orders of magnitude more than the bid, so it is
      capped
    * past the end of the flight the expected spend has stopped growing, so an ad
      whose budget is already spent must stop bidding rather than divide by a
      near-zero remainder

  This is a pacing signal, not a budget control: `Mora.Budget` decides whether an ad
  may win at all. Both have to agree, or pacing will happily bid on a dead budget.
  """

  alias Mora.Measurement.Ad, as: AdMeasurement

  # The largest multiple a paced bid may be scaled by, however far behind the
  # campaign is.
  @max_multiplier 10.0

  # Below this much spend the ratio is meaningless; the campaign is simply early.
  @min_spend 0.01

  @doc "The largest multiple pacing may apply to a bid."
  def max_multiplier, do: @max_multiplier

  def compute({aid, sid, budget, time_range, cost_bias}) do
    current_bid = AdMeasurement.query_current_bid(aid, cost_bias)
    spent = AdMeasurement.query_spent(aid, sid, time_range)
    expected = calculate_expected_spent(budget, time_range)

    case pacing_outcome(expected, spent) do
      {:ok, multiplier} -> current_bid * multiplier
      :exhausted -> 0.0
    end
  end

  @doc """
  The pacing multiplier for an expected and actual spend.

  Returns 1.0 when the campaign is on pace, a value below 1.0 when it is ahead of
  schedule, and one up to `max_multiplier` when it is behind.
  """
  @spec pacing_multiplier(float(), float()) :: float()
  def pacing_multiplier(expected, spent) do
    cond do
      # too early to tell; bidding at face value beats dividing by almost nothing
      spent < @min_spend -> 1.0
      spent <= 0 -> 1.0
      true -> min(expected / spent, @max_multiplier)
    end
  end

  @doc """
  Whether to bid at all, and at what multiple.

  A campaign that has already spent more than its fair share is `:exhausted`.
  Returning 0 rather than a token bid means it cannot win a slot it cannot pay for.
  """
  @spec pacing_outcome(float(), float()) :: {:ok, float()} | :exhausted
  def pacing_outcome(expected, spent) do
    if spent > 0 and spent > expected do
      :exhausted
    else
      {:ok, pacing_multiplier(expected, spent)}
    end
  end

  @doc """
  How much of the budget *should* have been spent by now.

  Clamped to the flight window: past the end, the whole budget is expected, and a
  negative elapsed time (a clock skew or a bad `from`) cannot invert the result.
  """
  @spec calculate_expected_spent(float(), map()) :: float()
  def calculate_expected_spent(budget, %{from: from, to: to}) do
    total_duration = DateTime.diff(to, from, :second)
    elapsed_duration = DateTime.diff(DateTime.utc_now(), from, :second)

    cond do
      # a degenerate window would divide by zero
      total_duration <= 0 ->
        budget

      elapsed_duration <= 0 ->
        0.0

      elapsed_duration >= total_duration ->
        budget

      true ->
        budget * (elapsed_duration / total_duration)
    end
  end
end
