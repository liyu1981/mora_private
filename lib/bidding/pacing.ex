defmodule Mora.Bidding.Pacing do
  alias Mora.Measurement.Ad, as: AdMeasurement

  def compute(:cpm, {aid, sid, budget, time_range, :cpm}) do
    current_cpm = AdMeasurement.query_current_bid(aid, :cpm)
    spent = AdMeasurement.query_spent(aid, sid, time_range)
    expected_spent = calculate_expected_spent(budget, time_range)
    pacing_adjustment = expected_spent / spent
    current_cpm * pacing_adjustment
  end

  def compute(:cpc, {aid, sid, budget, time_range, :cpc}) do
    current_cpc = AdMeasurement.query_current_bid(aid, :cpc)
    spent = AdMeasurement.query_spent(aid, sid, time_range)
    expected_spent = calculate_expected_spent(budget, time_range)
    pacing_adjustment = expected_spent / spent
    current_cpc * pacing_adjustment
  end

  def compute(:cpa, {aid, sid, budget, time_range, :cpa}) do
    current_cpa = AdMeasurement.query_current_bid(aid, :cpa)
    spent = AdMeasurement.query_spent(aid, sid, time_range)
    expected_spent = calculate_expected_spent(budget, time_range)
    pacing_adjustment = expected_spent / spent
    current_cpa * pacing_adjustment
  end

  def calculate_expected_spent(budget, %{from: from, to: to}) do
    total_duration = DateTime.diff(to, from, :second)
    elapsed_duration = DateTime.diff(DateTime.utc_now(), from, :second)
    budget * (elapsed_duration / total_duration)
  end
end
