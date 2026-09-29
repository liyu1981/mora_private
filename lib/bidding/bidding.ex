defmodule Mora.Bidding do
  alias Mora.Bidding.Planner

  def place_bids(%{ads_recalled: ads_recalled} = pipeline) do
    ads_biddings = Enum.map(ads_recalled, &Planner.plan/1)
    pipeline |> Map.put(:ads_biddings, ads_biddings)
  end
end
