defmodule Mora.AuctionEngine.Types do
  @type bid :: %{
    required(:id) => String.t(),
    required(:ecpm) => float(),
  }

  @type bid_context :: %{
    optional(:ctr) => float(),
    optional(:cvr) => float(),
    optional(:adjustment) => float(),
  }

  @type slot :: %{
    required(:id) => String.t(),
    optional(:ctr) => float(),
  }

  @type auction_request :: %{
    required(:id) => String.t(),
    required(:bids) => [bid()],
    required(:slots) => [slot()],
  }

  @type winner_bids :: %{
    required(:bid) => bid(),
    required(:track_id) => String.t(),
    required(:cost) => float(),
  }

  @type auction_results :: %{
    required(:id) => String.t(),
    required(:req_id) => String.t(),
    required(:winning_bids) => [winner_bids()],
  }

  @type original_bid :: %{
    required(:id) => String.t(),
    required(:bid_value) => %{
      required(:type) => :cpc | :cpm | :cpa,
      required(:value) => float(),
    },
  }

  @type bid_adjustment_fn :: (float() -> float())
  @type cpc_to_cpm_fn :: (float() -> float())
  @type cpa_to_cpm_fn :: (float() -> float())

  @type bid_calculate_context :: %{
    optional(:cpc_to_cpm) => (String.t(), float() -> float()),
    optional(:cpa_to_cpm) => (String.t(), float() -> float()),
  }
end
