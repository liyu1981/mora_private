defmodule Mora.Bidding do
  def place_bids(%{ads_recalled: ads_recalled} = pipeline) do
    ads_biddings = Enum.map(ads_recalled, &Mora.Bidding.Planner.plan/1)
    pipeline |> Map.put(:ads_biddings, ads_biddings)
  end
end
