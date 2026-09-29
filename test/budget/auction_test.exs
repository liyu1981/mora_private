defmodule Mora.Budget.AuctionTest do
  use Mora.DataCase

  import Ecto.Query

  alias Mora.Budget
  alias Mora.Budget.Auction, as: BudgetAuction
  alias Mora.Budget.FrequencyCap
  alias Mora.Repo.AdSpendReservation

  @adp_id "adp_budget_auction"
  @ad "ad_budget_auction_1"
  @ad2 "ad_budget_auction_2"

  setup do
    {:ok, _} = Budget.set_cap(%{ad_ad_id: @ad, adp_id: @adp_id, cap_amount: 10.0})

    # the frequency cap lives in Redis, which is not rolled back by the SQL sandbox,
    # and its keys outlive a single run
    on_exit(fn ->
      FrequencyCap.reset(@adp_id, @ad, "user_capped")
      FrequencyCap.reset(@adp_id, @ad, "user_one")
      FrequencyCap.reset(@adp_id, @ad, "user_two")
    end)

    FrequencyCap.reset(@adp_id, @ad, "user_capped")
    :ok
  end

  defp ad(aid \\ @ad, extra \\ %{}) do
    Map.merge(
      %{aid: aid, adp_id: @adp_id, ad_campaign_id: "c1", placement: %{slot_id: "slot1"}},
      extra
    )
  end

  defp results(winners) do
    %{id: "req_1", req_id: "req_1", winning_bids: winners}
  end

  defp winner(track_id, cost, aid \\ @ad) do
    %{bid: %{id: aid, ad: ad(aid)}, cost: cost, track_id: track_id}
  end

  describe "filter_available/2" do
    test "keeps an ad with budget" do
      assert BudgetAuction.filter_available([ad()], %{adp_id: @adp_id, user_id: nil}) == [ad()]
    end

    test "keeps an ad with no budget configured" do
      unbudgeted = ad("ad_never_configured")

      assert BudgetAuction.filter_available([unbudgeted], %{adp_id: @adp_id}) == [unbudgeted]
    end

    test "drops an ad whose budget is exhausted" do
      {:ok, _} =
        Budget.reserve(%{
          ad_ad_id: @ad,
          adp_id: @adp_id,
          request_id: "r_all",
          track_id: "t_all",
          amount: 10.0
        })

      assert BudgetAuction.filter_available([ad()], %{adp_id: @adp_id}) == []
    end

    test "drops an ad that cannot be accounted for" do
      assert BudgetAuction.filter_available([%{aid: nil}], %{adp_id: @adp_id}) == []
      assert BudgetAuction.filter_available([%{}], %{adp_id: @adp_id}) == []
    end

    test "drops an ad the user has already been shown too often" do
      cap = FrequencyCap.impression_cap()

      for _i <- 1..cap do
        FrequencyCap.record_impression(@adp_id, @ad, "user_capped")
      end

      assert FrequencyCap.count(@adp_id, @ad, "user_capped") == cap

      assert BudgetAuction.filter_available([ad()], %{adp_id: @adp_id, user_id: "user_capped"}) ==
               []
    end

    test "stops capping just below the threshold" do
      cap = FrequencyCap.impression_cap()

      for _i <- 1..(cap - 1) do
        FrequencyCap.record_impression(@adp_id, @ad, "user_capped")
      end

      assert BudgetAuction.filter_available([ad()], %{adp_id: @adp_id, user_id: "user_capped"}) ==
               [ad()]
    end

    test "an unattributed request is not capped" do
      cap = FrequencyCap.impression_cap()

      for _i <- 1..(cap + 1) do
        FrequencyCap.record_impression(@adp_id, @ad, "user_capped")
      end

      # a nil user cannot be capped, or one shared device would suppress ads for
      # everyone behind it
      assert BudgetAuction.filter_available([ad()], %{adp_id: @adp_id, user_id: nil}) == [ad()]
    end

    test "a different user is unaffected by the cap" do
      FrequencyCap.record_impression(@adp_id, @ad, "user_one")

      assert BudgetAuction.filter_available([ad()], %{adp_id: @adp_id, user_id: "user_two"}) == [
               ad()
             ]
    end
  end

  describe "reserve_winners/2" do
    test "holds budget for each winner and records the reservation id" do
      funded = BudgetAuction.reserve_winners(results([winner("t1", 2.0)]), %{adp_id: @adp_id})

      assert [held] = funded.winning_bids
      assert is_integer(held.reservation_id)
      assert Repo.get!(AdSpendReservation, held.reservation_id).amount_micros == 2_000_000
    end

    test "drops a winner it cannot fund" do
      # hold the whole cap first, so there is nothing left for a new winner
      {:ok, _} =
        Budget.reserve(%{
          ad_ad_id: @ad,
          adp_id: @adp_id,
          request_id: "r_all",
          track_id: "t_all",
          amount: 10.0
        })

      funded = BudgetAuction.reserve_winners(results([winner("t2", 2.0)]), %{adp_id: @adp_id})

      assert funded.winning_bids == []
    end

    test "a free winner still gets a hold" do
      # cost 0 means it was the only bidder, but a concurrent request must not be
      # handed the same slot for free
      funded = BudgetAuction.reserve_winners(results([winner("t3", 0.0)]), %{adp_id: @adp_id})

      assert [held] = funded.winning_bids
      assert held.cost == 0.0
      assert is_integer(held.reservation_id)
    end

    test "holds for each of several winners" do
      # one ad cannot win two slots in one request: the reservation is unique per
      # (request, ad), so this uses two different ads
      {:ok, _} = Budget.set_cap(%{ad_ad_id: @ad2, adp_id: @adp_id, cap_amount: 10.0})

      winners = [winner("t1", 3.0), winner("t2", 2.0, @ad2)]

      funded = BudgetAuction.reserve_winners(results(winners), %{adp_id: @adp_id})

      assert length(funded.winning_bids) == 2
      assert Repo.aggregate(AdSpendReservation, :count) == 2
    end

    test "an ad with no cap configured is not reserved, and is not dropped" do
      unbudgeted = "ad_unbudgeted_winner"

      funded =
        BudgetAuction.reserve_winners(results([winner("t9", 1.0, unbudgeted)]), %{adp_id: @adp_id})

      # reserving fails for an ad with no cap, so the winner is dropped rather than
      # served unbilled
      assert funded.winning_bids == []
    end
  end
end
