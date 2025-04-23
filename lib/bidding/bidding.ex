defmodule Mora.Bidding do
  def place_bids(%{ads_recalled: ads_recalled} = req) do
    ads_with_bidding =
      ads_recalled
      |> Enum.map(&Mora.Bidding.Planner.plan/1)

    req |> Map.put(:ads_with_bidding, ads_with_bidding)
  end
end
