defmodule Mora.AuctionEngine.BidCalculator do

  alias Mora.AuctionEngine.Types, as: T

  @spec genfn_bid_adjustment(float()) :: T.bid_adjustment_fn()
  def genfn_bid_adjustment(adjustment) when adjustment >= 0 do
    fn x -> x * adjustment end
  end

  @spec genfn_cpc_to_cpm(float()) :: T.cpc_to_cpm_fn()
  def genfn_cpc_to_cpm(ctr) do
    fn value -> value / ctr end
  end

  @spec genfn_cpa_to_cpm(float(), float()) :: T.cpa_to_cpm_fn()
  def genfn_cpa_to_cpm(ctr, cvr) do
    fn value -> value / ctr / cvr end
  end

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
      ecpm: adjustments.(context.cpc_to_cpm.(original_bid.bid_value.value))
    }
  end

  def calculate_bid(%{ bid_value: %{ type: :cpa } } = original_bid, context, adjustments) do
    %{
      id: original_bid.id,
      ecpm: adjustments.(context.cpa_to_cpm.(original_bid.bid_value.value))
    }
  end
end
