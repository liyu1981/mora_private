defmodule Mora.TenancyTest do
  @moduledoc """
  Tenant isolation.

  Mora is multi-tenant by publisher: a token carries an `adp_id` and every query has to
  honour it. These tests pin that, because the ids involved (`ad_ad_id`, `track_id`) are
  nanoids — globally unique, so a missing publisher filter fails *open* and nothing
  fails. Isolation has to be enforced, not assumed.
  """

  use Mora.DataCase

  import Ecto.Query

  alias Mora.Budget
  alias Mora.Budget.Auction, as: BudgetAuction
  alias Mora.Repo
  alias Mora.Repo.AdBudgetDailyCap
  alias Mora.Repo.AdSpendReservation

  @adp_a "adp_tenant_a"
  @adp_b "adp_tenant_b"
  @ad_a1 "tenant_a_ad_1"
  @ad_b1 "tenant_b_ad_1"

  setup do
    {:ok, _} = Budget.set_cap(%{ad_ad_id: @ad_a1, adp_id: @adp_a, cap_amount: 10.0})
    {:ok, _} = Budget.set_cap(%{ad_ad_id: @ad_b1, adp_id: @adp_b, cap_amount: 10.0})
    :ok
  end

  defp cap(ad_ad_id) do
    Repo.get_by(AdBudgetDailyCap, ad_ad_id: ad_ad_id, day: Date.utc_today())
  end

  test "a cap is not readable across publishers" do
    assert Budget.cap(@ad_a1, @adp_a)
    # the same ad id under the wrong publisher resolves to nothing
    assert Budget.cap(@ad_a1, @adp_b) == nil
    assert Budget.cap(@ad_b1, @adp_b)
    assert Budget.cap(@ad_b1, @adp_a) == nil
  end

  test "available budget is zero across a publisher boundary" do
    assert Budget.available_micros(@ad_a1, @adp_a) == 10_000_000
    assert Budget.available_micros(@ad_a1, @adp_b) == 0
  end

  test "a reservation cannot be made against another publisher's ad" do
    assert {:error, :no_budget} =
             Budget.reserve(%{
               ad_ad_id: @ad_a1,
               adp_id: @adp_b,
               request_id: "cross_1",
               track_id: "cross_1",
               amount: 1.0
             })

    # and the other publisher's hold is untouched
    assert cap(@ad_a1).reserved_micros == 0
  end

  test "a reservation without a publisher is refused" do
    assert {:error, :missing_adp_id} =
             Budget.reserve(%{
               ad_ad_id: @ad_a1,
               request_id: "no_adp",
               track_id: "no_adp",
               amount: 1.0
             })
  end

  test "a track id cannot commit another publisher's hold" do
    {:ok, _} =
      Budget.reserve(%{
        ad_ad_id: @ad_a1,
        adp_id: @adp_a,
        request_id: "own",
        track_id: "shared_track",
        amount: 1.0
      })

    # publisher B fires the same track id: it must not commit A's hold
    {:ok, :committed} =
      Budget.commit(%{ad_ad_id: @ad_a1, adp_id: @adp_b, track_id: "shared_track"})

    # the ledger recorded the event, but A's hold is still held rather than spent
    assert cap(@ad_a1).spent_micros == 0
    assert cap(@ad_a1).reserved_micros == 1_000_000
  end

  test "a publisher's own track id still commits its hold" do
    {:ok, reservation} =
      Budget.reserve(%{
        ad_ad_id: @ad_a1,
        adp_id: @adp_a,
        request_id: "mine",
        track_id: "mine_track",
        amount: 1.0
      })

    {:ok, :committed} =
      Budget.commit(%{ad_ad_id: @ad_a1, adp_id: @adp_a, track_id: "mine_track"})

    assert cap(@ad_a1).spent_micros == 1_000_000
    assert Repo.get(AdSpendReservation, reservation.id).status == :committed
  end

  test "an ad with budget for another publisher is not servable" do
    # B's budget row exists, so the ad looks budgeted — but not for A
    ad = %{aid: @ad_a1, adp_id: @adp_a}

    assert BudgetAuction.servable?(ad, @adp_a, "user") == true
    assert BudgetAuction.servable?(ad, @adp_b, "user") == false
  end

  test "an ad with no publisher on the request is never servable" do
    assert BudgetAuction.servable?(%{aid: @ad_a1}, nil, "user") == false
    assert BudgetAuction.servable?(%{aid: nil}, @adp_a, "user") == false
  end

  test "reserving for one publisher does not move another publisher's cap" do
    {:ok, _} =
      Budget.reserve(%{
        ad_ad_id: @ad_a1,
        adp_id: @adp_a,
        request_id: "iso",
        track_id: "iso",
        amount: 4.0
      })

    assert cap(@ad_a1).reserved_micros == 4_000_000
    assert cap(@ad_b1).reserved_micros == 0
    assert cap(@ad_b1).cap_micros == 10_000_000
  end
end
