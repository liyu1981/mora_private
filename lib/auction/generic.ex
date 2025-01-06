defmodule Mora.Auction.Generic do
  @type bidding :: %{
    required(:id) => String.t(),
    required(:ecpm) => float(),
  }

  @type auction_request :: %{
    required(:id) => String.t(),
    required(:bids) => [bidding()],
    required(:slot_count) => integer(),
  }

  @type winner_bids :: %{
    required(:bidding) => bidding(),
    required(:cost) => float(),
  }

  @type auction_results :: %{
    required(:id) => String.t(),
    required(:req_id) => String.t(),
    required(:winning_bids) => [winner_bids()],
  }
end
