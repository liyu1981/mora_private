defmodule Mora.Measurement.Ad do
  def query_current_bid(_aid, :cpm) do
    # Simulate a query to get the current CPM bid for the ad
    # In a real implementation, this would query a database or an external service
    0.5
  end

  def query_current_bid(_aid, :cpc) do
    # Simulate a query to get the current CPC bid for the ad
    # In a real implementation, this would query a database or an external service
    0.03
  end

  def query_current_bid(_aid, :cpa) do
    # Simulate a query to get the current CPA bid for the ad
    # In a real implementation, this would query a database or an external service
    0.00065
  end

  def query_spent(_aid, _sid, %{from: _from, to: _to} = _time_range) do
    # Simulate a query to get the spent amount for the ad in the given time range
    # In a real implementation, this would query a database or an external service
    10.0
  end
end
