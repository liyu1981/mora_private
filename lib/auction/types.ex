defmodule Mora.Auction.Types do
  @type auction_type :: :gsp | :vcg

  @type bid :: %{
          required(:id) => String.t(),
          optional(:cpm) => float(),
          optional(:cpc) => float(),
          optional(:cpa) => float(),
          optional(:ocpm) => float()
        }

  @type normalized_bid ::
          bid()
          | %{
              required(:ecpm) => float()
            }

  @type slot :: %{
          required(:id) => String.t(),
          optional(:ctr) => float()
        }

  @type auction_request :: %{
          required(:id) => String.t(),
          required(:bids) => [bid()],
          required(:slots) => [slot()]
        }

  @type winner_bids :: %{
          required(:bid) => bid(),
          required(:track_id) => String.t(),
          required(:cost) => float()
        }

  @type auction_results :: %{
          required(:id) => String.t(),
          required(:req_id) => String.t(),
          required(:winning_bids) => [winner_bids()]
        }

  @type bid_adjustment_fn :: (float() -> float())
  @type cpc_to_cpm_fn :: (float() -> float())
  @type cpa_to_cpm_fn :: (float() -> float())
end
