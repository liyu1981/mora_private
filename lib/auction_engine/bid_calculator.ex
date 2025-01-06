defmodule Mora.AuctionEngine.BidCalculator do

  alias Mora.AuctionEngine.Types, as: T

  @spec calculate_bid(T.original_bid(), T.bid_calculate_context(), T.bid_adjustment_fn()) :: T.bid()
  def calculate_bid(%{ bid_value: %{ type: :cpm } } = original_bid, _context, adjustments) do
    %{
      id: original_bid.id,
      ecpm: adjustments.(original_bid.bid_value.value)
    }
  end

  def calculate_bid(%{ bid_value: %{ type: :cpc } } = original_bid, context, adjustments) do
    %{
      id: original_bid.id,
      ecpm: adjustments.(context.cpc_to_cpm.(original_bid.id, original_bid.bid_value.value))
    }
  end

  def calculate_bid(%{ bid_value: %{ type: :cpa } } = original_bid, context, adjustments) do
    %{
      id: original_bid.id,
      ecpm: adjustments.(context.cpa_to_cpm.(original_bid.id, original_bid.bid_value.value))
    }
  end
end
