defmodule Mora.BudgetTest do
  @moduledoc """
  The authoritative spend ledger.

  These tests assert on database state rather than return values alone, because the
  failure mode that matters is a cap that *looks* right while the stored totals
  disagree.
  """

  use Mora.DataCase

  import Ecto.Query

  alias Mora.Budget
  alias Mora.Repo
  alias Mora.Repo.AdBudgetDailyCap
  alias Mora.Repo.AdSpendLedger
  alias Mora.Repo.AdSpendReservation

  @adp_id "adp_budget"
  @ad "ad_budget_1"
  @ad2 "ad_budget_2"

  setup do
    {:ok, _} = Budget.set_cap(%{ad_ad_id: @ad, adp_id: @adp_id, cap_amount: 10.0})
    :ok
  end

  defp reserve_attrs(overrides \\ %{}) do
    Map.merge(
      %{
        ad_ad_id: @ad,
        adp_id: @adp_id,
        request_id: "req_budget_1",
        track_id: "track_budget_1",
        amount: 1.0
      },
      overrides
    )
  end

  defp cap!(ad_ad_id \\ @ad) do
    Repo.get_by!(AdBudgetDailyCap, ad_ad_id: ad_ad_id, day: Budget.today())
  end

  describe "money conversion" do
    test "round-trips through integer micros" do
      assert Budget.to_micros(1.0) == 1_000_000
      assert Budget.to_micros(0.000001) == 1
      assert Budget.to_amount(1_000_000) == 1.0
    end

    test "rounds rather than truncating a tiny bid" do
      # truncating would make a sub-micros bid free
      assert Budget.to_micros(0.0000005) == 1
      assert Budget.to_micros(0.0000004) == 0
    end

    test "accepts integers" do
      assert Budget.to_micros(2) == 2_000_000
    end
  end

  describe "set_cap/1" do
    test "creates a cap row" do
      assert cap!().cap_micros == 10_000_000
      assert cap!().spent_micros == 0
      assert cap!().reserved_micros == 0
    end

    test "is idempotent for the same ad and day" do
      {:ok, _} = Budget.set_cap(%{ad_ad_id: @ad, adp_id: @adp_id, cap_amount: 25.0})

      assert cap!().cap_micros == 25_000_000
      assert Repo.aggregate(from(c in AdBudgetDailyCap, where: c.ad_ad_id == ^@ad), :count) == 1
    end

    test "raising the cap leaves spend and live holds alone" do
      {:ok, reservation} = Budget.reserve(reserve_attrs(%{amount: 3.0}))

      {:ok, _} = Budget.set_cap(%{ad_ad_id: @ad, adp_id: @adp_id, cap_amount: 50.0})

      # a top-up must not orphan the hold: the sweeper would later release a hold the
      # totals no longer counted, driving reserved_micros negative
      assert cap!().cap_micros == 50_000_000
      assert cap!().reserved_micros == 3_000_000
      assert Repo.get(AdSpendReservation, reservation.id).status == :reserved
    end

    test "a sweep after a top-up does not drive the hold negative" do
      {:ok, reservation} = Budget.reserve(reserve_attrs(%{amount: 3.0}))
      {:ok, _} = Budget.set_cap(%{ad_ad_id: @ad, adp_id: @adp_id, cap_amount: 50.0})

      Repo.update_all(
        from(r in AdSpendReservation, where: r.id == ^reservation.id),
        set: [expires_at: DateTime.add(DateTime.utc_now(), -60, :second)]
      )

      assert {:ok, 1} = Budget.sweep_expired()

      assert cap!().reserved_micros == 0
    end

    test "an explicit reset zeroes the totals and closes live holds" do
      {:ok, reservation} = Budget.reserve(reserve_attrs(%{amount: 3.0}))

      {:ok, _} = Budget.set_cap(%{ad_ad_id: @ad, adp_id: @adp_id, cap_amount: 10.0, reset: true})

      assert cap!().cap_micros == 10_000_000
      assert cap!().reserved_micros == 0
      assert Repo.get(AdSpendReservation, reservation.id).status == :released

      # and a later sweep must not release it a second time
      assert {:ok, 0} = Budget.sweep_expired()
      assert cap!().reserved_micros == 0
    end
  end

  describe "reserve/1" do
    test "holds the amount and records a reservation" do
      assert {:ok, reservation} = Budget.reserve(reserve_attrs())

      assert reservation.amount_micros == 1_000_000
      assert reservation.status == :reserved
      assert cap!().reserved_micros == 1_000_000
      assert cap!().spent_micros == 0
    end

    test "an ad with no cap cannot be reserved" do
      assert {:error, :no_budget} = Budget.reserve(reserve_attrs(%{ad_ad_id: @ad2}))
    end

    test "refuses when the amount exceeds the cap" do
      assert {:error, :insufficient_budget} =
               Budget.reserve(reserve_attrs(%{amount: 11.0, request_id: "r2"}))
    end

    test "refuses once the cap is fully reserved" do
      {:ok, _} = Budget.reserve(reserve_attrs(%{amount: 10.0, track_id: "t_a"}))

      assert {:error, :insufficient_budget} =
               Budget.reserve(reserve_attrs(%{request_id: "r3", track_id: "t_b", amount: 0.1}))
    end

    test "reservations accumulate" do
      {:ok, _} = Budget.reserve(reserve_attrs(%{request_id: "r1", track_id: "t1", amount: 3.0}))
      {:ok, _} = Budget.reserve(reserve_attrs(%{request_id: "r2", track_id: "t2", amount: 2.0}))

      assert cap!().reserved_micros == 5_000_000
      assert Budget.available_micros(@ad, @adp_id) == 5_000_000
    end

    test "a retried request cannot reserve the same ad twice" do
      {:ok, _} = Budget.reserve(reserve_attrs())

      # the unique index on (request_id, ad_ad_id) is the real guard
      assert_raise Ecto.ConstraintError, fn ->
        Budget.reserve(reserve_attrs())
      end
    end
  end

  describe "commit/1" do
    test "turns a hold into spend and writes the ledger" do
      {:ok, reservation} = Budget.reserve(reserve_attrs())

      assert {:ok, :committed} =
               Budget.commit(%{ad_ad_id: @ad, adp_id: @adp_id, track_id: "track_budget_1"})

      assert cap!().spent_micros == 1_000_000
      assert cap!().reserved_micros == 0

      assert Repo.get(AdSpendReservation, reservation.id).status == :committed

      assert [entry] =
               Repo.all(from l in AdSpendLedger, where: l.ad_ad_id == ^@ad)

      assert entry.amount_micros == 1_000_000
      assert entry.kind == :impression
      assert entry.track_id == "track_budget_1"
      assert entry.reservation_id == reservation.id
    end

    test "a replayed impression does not double count" do
      {:ok, _} = Budget.reserve(reserve_attrs())

      {:ok, :committed} =
        Budget.commit(%{ad_ad_id: @ad, adp_id: @adp_id, track_id: "track_budget_1"})

      {:ok, :committed} =
        Budget.commit(%{ad_ad_id: @ad, adp_id: @adp_id, track_id: "track_budget_1"})

      assert cap!().spent_micros == 1_000_000
      assert Repo.aggregate(from(l in AdSpendLedger, where: l.ad_ad_id == ^@ad), :count) == 1
    end

    test "an impression with no reservation is still recorded in the ledger" do
      # the reservation may have been swept already; the spend must not be lost
      assert {:ok, :committed} =
               Budget.commit(%{
                 ad_ad_id: @ad,
                 adp_id: @adp_id,
                 track_id: "track_unknown",
                 kind: :impression
               })

      assert cap!().spent_micros == 0

      assert [_entry] = Repo.all(from l in AdSpendLedger, where: l.track_id == "track_unknown")
    end
  end

  describe "release/1" do
    test "returns the hold" do
      {:ok, reservation} = Budget.reserve(reserve_attrs(%{amount: 4.0}))
      assert cap!().reserved_micros == 4_000_000

      assert {:ok, :released} = Budget.release(reservation.id)

      assert cap!().reserved_micros == 0
      assert Repo.get(AdSpendReservation, reservation.id).status == :released
    end

    test "is idempotent" do
      {:ok, reservation} = Budget.reserve(reserve_attrs())
      {:ok, :released} = Budget.release(reservation.id)

      assert {:ok, :noop} = Budget.release(reservation.id)
      assert cap!().reserved_micros == 0
    end

    test "releasing a committed reservation does not refund it" do
      {:ok, reservation} = Budget.reserve(reserve_attrs())

      {:ok, :committed} =
        Budget.commit(%{ad_ad_id: @ad, adp_id: @adp_id, track_id: "track_budget_1"})

      assert {:ok, :noop} = Budget.release(reservation.id)
      assert cap!().spent_micros == 1_000_000
    end

    test "a nil id is a no-op" do
      assert {:ok, :noop} = Budget.release(nil)
    end
  end

  describe "sweep_expired/1" do
    test "returns the hold of a reservation that never committed" do
      {:ok, reservation} = Budget.reserve(reserve_attrs(%{amount: 2.0}))

      # backdate it past the TTL
      Repo.update_all(
        from(r in AdSpendReservation, where: r.id == ^reservation.id),
        set: [expires_at: DateTime.add(DateTime.utc_now(), -60, :second)]
      )

      assert {:ok, 1} = Budget.sweep_expired()

      assert cap!().reserved_micros == 0
      assert Repo.get(AdSpendReservation, reservation.id).status == :expired
    end

    test "leaves a live reservation alone" do
      {:ok, _} = Budget.reserve(reserve_attrs())

      assert {:ok, 0} = Budget.sweep_expired()
      assert cap!().reserved_micros == 1_000_000
    end
  end

  describe "spent_between/3" do
    test "sums the ledger over a window" do
      now = DateTime.utc_now()

      {:ok, _} =
        Budget.record_spend(%{
          ad_ad_id: @ad,
          adp_id: @adp_id,
          kind: :impression,
          amount: 1.5,
          occurred_at: DateTime.add(now, -60, :second)
        })

      {:ok, _} =
        Budget.record_spend(%{
          ad_ad_id: @ad,
          adp_id: @adp_id,
          kind: :impression,
          amount: 2.5,
          occurred_at: DateTime.add(now, -30, :second)
        })

      from_time = DateTime.add(now, -3600, :second)
      to_time = DateTime.add(now, 60, :second)

      assert Budget.spent_between(@ad, from_time, to_time) == 4.0
    end
  end
end
