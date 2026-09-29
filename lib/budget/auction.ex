defmodule Mora.Budget.Auction do
  @moduledoc """
  Connects the budget ledger to the serving pipeline.

  Two steps, because one is not enough:

    * `filter_available/2` runs *before* the auction and drops ads that cannot be paid
      for, or that the user has already been shown too often. Skipping the work is
      better than running an auction and discarding the winner.
    * `reserve_winners/2` runs *after* the auction and holds budget for each winner.
      This is the authoritative guard: `filter_available/2` is only a read, and
      between that read and the reserve another request may have spent the budget.

  A winner whose reservation fails is dropped, so a request is never served an ad the
  advertiser was not charged for.
  """

  require Logger

  alias Mora.Budget
  alias Mora.Budget.FrequencyCap
  alias Mora.Render
  alias Mora.Repo.AdBudgetDailyCap

  @doc """
  Drops ads that cannot be served: no remaining budget, or the user has already been
  shown them too often.
  """
  @spec filter_available([map()], map()) :: [map()]
  def filter_available(ads, pipeline) do
    adp_id = Map.get(pipeline, :adp_id)
    user_id = Map.get(pipeline, :user_id)

    Enum.filter(ads, fn ad ->
      servable?(ad, adp_id, user_id)
    end)
  end

  @doc "Whether an ad can be served to this user right now."
  @spec servable?(map(), String.t() | nil, any()) :: boolean()
  def servable?(ad, adp_id, user_id) do
    ad_ad_id = Map.get(ad, :aid)

    # an ad we cannot account for is an ad we cannot bill, so do not serve it
    is_binary(ad_ad_id) and is_binary(adp_id) and has_budget?(ad_ad_id, adp_id) and
      not FrequencyCap.reached?(adp_id, ad_ad_id, user_id)
  end

  @doc """
  Whether the ad has budget left, for this publisher.

  Three cases, and the middle one is the one that matters:

    * a cap exists for this ad *and* this publisher — servable while money remains
    * a cap exists for this ad but under *another* publisher — not servable. The ad is
      not this publisher's inventory, and treating the missing row as "unbudgeted"
      would fail open
    * no cap exists at all — budget control is opt-in, so an unbudgeted ad is servable.
      Reading that as "no money" would silently stop serving every unbudgeted ad
  """
  @spec has_budget?(String.t(), String.t() | nil) :: boolean()
  def has_budget?(ad_ad_id, adp_id) do
    cond do
      # a cap for this ad under this publisher: servable while money remains
      match?(%AdBudgetDailyCap{}, Budget.cap(ad_ad_id, adp_id)) ->
        Budget.available_micros(ad_ad_id, adp_id) > 0

      # a cap exists, but for another publisher: not this publisher's inventory
      match?(%AdBudgetDailyCap{}, Budget.cap(ad_ad_id)) ->
        false

      # no cap at all: budget control is opt-in
      true ->
        true
    end
  end

  @doc """
  Holds budget for every winner, returning the results with unfunded winners removed
  and each winner carrying its `:reservation_id`.
  """
  @spec reserve_winners(map(), map()) :: map()
  def reserve_winners(results, pipeline) do
    request_id = Map.get(results, :req_id) || Map.get(pipeline, :id)
    adp_id = Map.get(pipeline, :adp_id)

    funded =
      Enum.flat_map(Map.get(results, :winning_bids) || [], fn winner ->
        case reserve_winner(winner, request_id, adp_id) do
          {:ok, reservation} -> [Map.put(winner, :reservation_id, reservation.id)]
          {:error, _reason} -> []
        end
      end)

    Map.put(results, :winning_bids, funded)
  end

  defp reserve_winner(winner, request_id, adp_id) do
    bid = Map.get(winner, :bid) || %{}
    ad = Map.get(bid, :ad) || %{}
    ad_ad_id = Map.get(bid, :id) || Map.get(ad, :aid)

    # a winner that cost nothing (it was the only bidder) still gets a hold, so a
    # concurrent request cannot be handed the same slot for free
    amount = Map.get(winner, :cost) || 0.0

    case Budget.reserve(%{
           ad_ad_id: ad_ad_id,
           ad_campaign_id: Map.get(ad, :ad_campaign_id),
           adp_id: adp_id,
           slot_id: Render.slot_id(ad),
           request_id: request_id,
           track_id: Map.get(winner, :track_id),
           amount: amount
         }) do
      {:ok, reservation} ->
        {:ok, reservation}

      {:error, reason} ->
        Logger.warning("Dropping winner #{inspect(ad_ad_id)}: #{inspect(reason)}")
        {:error, reason}
    end
  end
end
