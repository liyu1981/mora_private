defmodule Mora.Budget.RollupTest do
  @moduledoc """
  The daily rollup.

  The ledger is append-only and never truncated, so anything that sums it gets slower
  forever — and one of those sums runs on the hot path of every paced bid. The rollup is
  bounded by (ad, day), so the sum is bounded too.

  The ledger stays authoritative: the rollup is a cache, and these tests pin that it
  agrees with the ledger and can be rebuilt from it.
  """

  use Mora.DataCase

  import Ecto.Query

  alias Mora.Budget
  alias Mora.Measurement.Ad
  alias Mora.Repo
  alias Mora.Repo.AdSpendDaily
  alias Mora.Repo.AdSpendLedger

  @adp_id "adp_rollup"
  @ad "ad_rollup_1"

  setup do
    {:ok, _} = Budget.set_cap(%{ad_ad_id: @ad, adp_id: @adp_id, cap_amount: 100.0})
    :ok
  end

  defp rollup do
    Repo.get_by(AdSpendDaily, ad_ad_id: @ad, day: Date.utc_today())
  end

  defp ledger_total do
    Repo.one(
      from l in AdSpendLedger,
        where: l.ad_ad_id == ^@ad,
        select: coalesce(sum(l.amount_micros), 0)
    )
  end

  test "recording spend updates the rollup for the day" do
    {:ok, _} =
      Budget.record_spend(%{
        ad_ad_id: @ad,
        adp_id: @adp_id,
        kind: :impression,
        amount: 2.5,
        occurred_at: DateTime.utc_now()
      })

    assert rollup().amount_micros == 2_500_000
  end

  test "a committed impression updates the rollup" do
    {:ok, _} =
      Budget.reserve(%{
        ad_ad_id: @ad,
        adp_id: @adp_id,
        request_id: "rollup_req",
        track_id: "rollup_track",
        amount: 1.5
      })

    Budget.commit(%{ad_ad_id: @ad, adp_id: @adp_id, track_id: "rollup_track"})

    assert rollup().amount_micros == 1_500_000
  end

  test "the rollup accumulates within a day instead of duplicating rows" do
    for amount <- [1.0, 2.0, 3.0] do
      {:ok, _} =
        Budget.record_spend(%{
          ad_ad_id: @ad,
          adp_id: @adp_id,
          kind: :impression,
          amount: amount,
          occurred_at: DateTime.utc_now()
        })
    end

    assert Repo.aggregate(from(d in AdSpendDaily, where: d.ad_ad_id == @ad), :count) == 1
    assert rollup().amount_micros == 6_000_000
  end

  test "the rollup agrees with the ledger" do
    for amount <- [1.25, 0.75] do
      {:ok, _} =
        Budget.record_spend(%{
          ad_ad_id: @ad,
          adp_id: @adp_id,
          kind: :impression,
          amount: amount,
          occurred_at: DateTime.utc_now()
        })
    end

    # sum() over a bigint comes back from Postgres as a Decimal
    assert rollup().amount_micros == Decimal.to_integer(ledger_total())
  end

  test "spent_between reads the rollup" do
    {:ok, _} =
      Budget.record_spend(%{
        ad_ad_id: @ad,
        adp_id: @adp_id,
        kind: :impression,
        amount: 4.0,
        occurred_at: DateTime.utc_now()
      })

    now = DateTime.utc_now()
    assert Budget.spent_between(@ad, DateTime.add(now, -3600, :second), now) == 4.0
  end

  test "pacing reads the rollup for an ad-scope flight window" do
    {:ok, _} =
      Budget.record_spend(%{
        ad_ad_id: @ad,
        adp_id: @adp_id,
        kind: :impression,
        amount: 3.0,
        occurred_at: DateTime.utc_now()
      })

    from = DateTime.utc_now() |> DateTime.add(-3, :day)
    to = DateTime.utc_now() |> DateTime.add(1, :day)

    assert Ad.query_spent(@ad, nil, %{from: from, to: to}) == 3.0
  end

  test "a slot-scoped window falls back to the ledger" do
    now = DateTime.utc_now()

    {:ok, _} =
      Budget.record_spend(%{
        ad_ad_id: @ad,
        adp_id: @adp_id,
        slot_id: "slot1",
        kind: :impression,
        amount: 2.0,
        occurred_at: now
      })

    assert Ad.query_spent(@ad, "slot1", %{from: now, to: now}) == 2.0
    # the rollup is not slot-aware, so a different slot is correctly zero
    assert Ad.query_spent(@ad, "slot2", %{from: now, to: now}) == 0.0
  end

  test "the rollup can be rebuilt from the ledger" do
    for amount <- [1.0, 2.0] do
      {:ok, _} =
        Budget.record_spend(%{
          ad_ad_id: @ad,
          adp_id: @adp_id,
          kind: :impression,
          amount: amount,
          occurred_at: DateTime.utc_now()
        })
    end

    # corrupt the cache, then rebuild from the authoritative ledger
    Repo.update_all(AdSpendDaily, set: [amount_micros: 999_999_999])
    assert rollup().amount_micros == 999_999_999

    assert {:ok, 1} = Budget.rebuild_rollup()
    assert rollup().amount_micros == Decimal.to_integer(ledger_total())
  end

  test "spending is attributed to the day it happened" do
    two_days_ago = DateTime.utc_now() |> DateTime.add(-2, :day)

    {:ok, _} =
      Budget.record_spend(%{
        ad_ad_id: @ad,
        adp_id: @adp_id,
        kind: :impression,
        amount: 5.0,
        occurred_at: two_days_ago
      })

    rows = Repo.all(from d in AdSpendDaily, where: d.ad_ad_id == @ad, select: d.day)
    assert DateTime.to_date(two_days_ago) in rows
  end
end
