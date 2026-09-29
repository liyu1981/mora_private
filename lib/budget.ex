defmodule Mora.Budget do
  @moduledoc """
  Authoritative budget accounting.

  Postgres is the source of truth for spend (see `docs/roadmap.md` D2); ClickHouse
  keeps an analytics copy that is never read for a budget decision.

  The model is reserve / commit / release:

    * a winning bid **reserves** its cost at auction time, so concurrent requests
      cannot both see budget that is already spoken for
    * an impression **commits** the reservation, turning the hold into spend
    * a request that never delivers an impression has its reservation **released**,
      by the caller on failure or by the sweeper after a TTL

  Money crosses this boundary as integer micros. The auction computes in floats, and
  repeatedly adding fractional CPM amounts in float drifts; converting once at the
  edge keeps the ledger exact.
  """

  import Ecto.Query

  alias Mora.Repo
  alias Mora.Repo.AdBudgetDailyCap
  alias Mora.Repo.AdSpendDaily
  alias Mora.Repo.AdSpendLedger
  alias Mora.Repo.AdSpendReservation

  @micros_per_unit 1_000_000
  @default_reservation_ttl_seconds 900
  @default_currency "USD"

  @type reservation_result :: {:ok, map()} | {:error, :insufficient_budget | :no_budget}

  @doc "Converts a currency amount in the major unit into integer micros."
  @spec to_micros(float() | integer()) :: integer()
  def to_micros(amount) when is_integer(amount), do: amount * @micros_per_unit

  def to_micros(amount) when is_float(amount) do
    # round rather than truncate: truncating a 0.0000005 bid would zero it out
    round(amount * @micros_per_unit)
  end

  def to_micros(_amount), do: 0

  @doc """
  Converts integer micros back to the major unit.

  Accepts a `Decimal` as well, because `sum/1` over a `bigint` column comes back from
  Postgres as one and silently coercing it to 0.0 would understate every spend.
  """
  @spec to_amount(integer() | Decimal.t() | float() | nil) :: float()
  def to_amount(%Decimal{} = micros), do: Decimal.to_float(micros) / @micros_per_unit
  def to_amount(micros) when is_integer(micros), do: micros / @micros_per_unit
  def to_amount(micros) when is_float(micros), do: micros / @micros_per_unit
  def to_amount(_micros), do: 0.0

  @doc """
  Coerces a summed micros value to an integer.

  `sum/1` over a `bigint` comes back from Postgres as a `Decimal`, which cannot be cast
  into an integer field, so every aggregate read goes through here.
  """
  @spec to_micros_int(integer() | Decimal.t() | nil) :: integer()
  def to_micros_int(%Decimal{} = micros), do: Decimal.to_integer(micros)
  def to_micros_int(micros) when is_integer(micros), do: micros
  def to_micros_int(_micros), do: 0

  @doc "How long a reservation may be held before the sweeper returns it."
  def reservation_ttl_seconds do
    Application.get_env(:mora, :budget_reservation_ttl_seconds, @default_reservation_ttl_seconds)
  end

  @doc "The UTC date a budget is drawn against."
  @spec today(Date.t() | nil) :: Date.t()
  def today(day \\ nil), do: day || Date.utc_today()

  @doc """
  Budget that may still be spent by `ad_ad_id` on `day`.

  Returns 0 when no cap has been configured, which means the ad is not budget
  controlled and must not be bid on by a budget-aware auction.
  """
  @spec available_micros(String.t(), String.t(), Date.t() | nil) :: integer()
  def available_micros(ad_ad_id, adp_id, day \\ nil) do
    case cap(ad_ad_id, adp_id, day) do
      nil -> 0
      cap -> AdBudgetDailyCap.available_micros(cap)
    end
  end

  @doc """
  The cap row for an ad and day, scoped to a publisher.

  The publisher is part of the lookup rather than an afterthought: `ad_ad_id` is a
  nanoid, so keying on it alone would let a caller that learned another publisher's ad
  id read that publisher's budget.
  """
  @spec cap(String.t(), String.t() | nil, Date.t() | nil) :: AdBudgetDailyCap.t() | nil
  def cap(ad_ad_id, adp_id \\ nil, day \\ nil) do
    query = from c in AdBudgetDailyCap, where: c.ad_ad_id == ^ad_ad_id and c.day == ^today(day)

    # a nil adp_id means "any publisher", which the servability check uses to tell a
    # missing row apart from another publisher's row; Ecto will not compare to nil
    query = if is_binary(adp_id), do: where(query, [c], c.adp_id == ^adp_id), else: query

    Repo.one(query)
  end

  @doc """
  Creates or updates the daily cap for an ad.

  `cap_amount` is in the major currency unit.

  Only the cap is touched. Spend and outstanding holds are running totals derived
  from the ledger, and zeroing them here would orphan every live reservation: the
  sweeper would then release holds that are no longer counted, driving
  `reserved_micros` negative. A new day is a new row, so there is no need to reset
  anything to start a fresh budget period.

  Pass `reset: true` to deliberately start the day over — that zeroes the totals
  *and* closes any outstanding reservations, so the two stay consistent.
  """
  @spec set_cap(map()) :: {:ok, AdBudgetDailyCap.t()} | {:error, term()}
  def set_cap(attrs) do
    day = today(Map.get(attrs, :day))
    cap_micros = attrs |> Map.get(:cap_amount, 0) |> to_micros()
    reset? = Map.get(attrs, :reset, false) == true

    Repo.transaction(fn ->
      cap =
        case Repo.get_by(AdBudgetDailyCap, ad_ad_id: attrs.ad_ad_id, day: day) do
          nil ->
            %AdBudgetDailyCap{}
            |> AdBudgetDailyCap.changeset(Map.merge(attrs, %{day: day, cap_micros: cap_micros}))
            |> Repo.insert!()

          existing ->
            totals =
              if reset?,
                do: %{spent_micros: 0, reserved_micros: 0},
                else: %{}

            existing
            |> AdBudgetDailyCap.changeset(
              Map.merge(attrs, Map.merge(%{day: day, cap_micros: cap_micros}, totals))
            )
            |> Repo.update!()
        end

      if reset? do
        # the holds are gone from the totals, so the rows must not be swept later and
        # decrement them a second time
        AdSpendReservation
        |> where([r], r.ad_ad_id == ^attrs.ad_ad_id and r.day == ^day and r.status == :reserved)
        |> update(set: [status: :released])
        |> Repo.update_all([])
      end

      cap
    end)
  end

  @doc """
  Reserves `amount` (major units) for a winning bid.

  The reservation and the increment of the daily cap happen in one transaction, and
  the increment is conditional on there being enough budget:

      UPDATE ad_budget_daily_cap
         SET reserved_micros = reserved_micros + $1
       WHERE ad_ad_id = $2 AND day = $3
         AND cap_micros - spent_micros - reserved_micros >= $1

  Doing it as one conditional statement rather than read-then-write is what stops two
  concurrent requests from both winning the last unit of budget.
  """
  @spec reserve(map()) :: reservation_result()
  def reserve(attrs) do
    amount_micros = attrs |> Map.get(:amount, 0) |> to_micros()
    ad_ad_id = attrs.ad_ad_id
    day = today(Map.get(attrs, :day))

    # The hold and the reservation row must both succeed, or neither: a hold with no
    # reservation can never be committed or released, and would strand budget until
    # the advertiser's cap was exhausted.
    #
    # Note the return shape: Repo.transaction/2 rolls back when the function returns
    # {:ok, _} or {:error, _}, so the reservation struct is returned bare.
    adp_id = Map.get(attrs, :adp_id)

    Repo.transaction(fn ->
      with :ok <- require_publisher!(adp_id),
           {:ok, cap} <- fetch_cap(ad_ad_id, adp_id, day),
           :ok <- increment_reserved(cap, amount_micros),
           {:ok, reservation} <- insert_reservation(attrs, amount_micros, day) do
        reservation
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc """
  Commits a reservation to spend, atomically with the ledger write.

  Called when an impression event arrives. A missing reservation still records the
  spend, because an impression for a request whose reservation already expired must
  not be lost from the ledger.
  """
  @spec commit(map()) :: {:ok, :committed} | {:error, term()}
  def commit(attrs) do
    reservation = find_reservation(attrs)

    Repo.transaction(fn ->
      case reservation do
        nil ->
          write_ledger(attrs, attrs |> Map.get(:amount, 0) |> to_micros(), nil)
          :committed

        reservation ->
          # only a still-held reservation can be committed; a replayed impression
          # must not double count
          if reservation.status == :reserved do
            Repo.update_all(
              from(r in AdSpendReservation, where: r.id == ^reservation.id),
              set: [status: :committed]
            )

            move_reserved_to_spent(reservation.ad_ad_id, reservation.amount_micros, reservation)
            write_ledger(attrs, reservation.amount_micros, reservation.id, reservation.day)
            :committed
          else
            :already_committed
          end
      end
    end)
    |> case do
      {:ok, :committed} -> {:ok, :committed}
      {:ok, :already_committed} -> {:ok, :committed}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Records a spend that has no reservation, e.g. a click priced independently."
  @spec record_spend(map()) :: {:ok, AdSpendLedger.t()} | {:error, term()}
  def record_spend(attrs) do
    amount_micros = attrs |> Map.get(:amount, 0) |> to_micros()
    day = today(Map.get(attrs, :day))

    entry =
      Repo.transaction(fn ->
        entry = insert_ledger!(attrs, amount_micros, nil)
        add_spent(attrs.ad_ad_id, amount_micros, day, attrs)
        # attributed to the day the spend happened, not the day it was written: a
        # late event landing in today's total would distort a day's pacing
        roll_up(attrs, amount_micros, occurred_day(attrs))
        entry
      end)

    case entry do
      {:ok, ledger} -> {:ok, ledger}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Returns an uncommitted reservation's budget to the pool.

  Idempotent: a reservation that is no longer `:reserved` is left alone.
  """
  @spec release(String.t() | nil) :: {:ok, :released | :noop} | {:error, term()}
  def release(nil), do: {:ok, :noop}

  def release(reservation_id) do
    Repo.transaction(fn ->
      case Repo.get(AdSpendReservation, reservation_id) do
        %{status: :reserved} = reservation ->
          Repo.update_all(
            from(r in AdSpendReservation, where: r.id == ^reservation_id),
            set: [status: :released]
          )

          release_reserved(
            reservation.ad_ad_id,
            reservation.amount_micros,
            reservation.day || today(),
            reservation.adp_id
          )

          :released

        _ ->
          :noop
      end
    end)
    |> case do
      {:ok, status} -> {:ok, status}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Releases reservations that were never committed within their TTL.

  Without this, a request that is served but never rendered (an SDK that drops the
  pixel, a user who bounces before the ad paints) would hold budget forever and
  starve the advertiser's own campaign.
  """
  @spec sweep_expired(integer()) :: {:ok, non_neg_integer()}
  def sweep_expired(limit \\ 500) do
    now = DateTime.utc_now()

    expired =
      Repo.all(
        from r in AdSpendReservation,
          where: r.status == :reserved and r.expires_at < ^now,
          order_by: [asc: r.expires_at],
          limit: ^limit
      )

    Enum.each(expired, fn reservation ->
      release(reservation.id)

      Repo.update_all(
        from(r in AdSpendReservation, where: r.id == ^reservation.id),
        set: [status: :expired]
      )
    end)

    {:ok, length(expired)}
  end

  @doc """
  Total committed spend for an ad over a window, in the major unit.

  Reads the daily rollup rather than the ledger: the ledger is append-only and never
  truncated, so summing it gets slower forever, while the rollup is bounded by
  (ad, day). Windows finer than a day are not served by this function; the ledger is
  there for that.
  """
  @spec spent_between(String.t(), DateTime.t(), DateTime.t()) :: float()
  def spent_between(ad_ad_id, from, to) do
    first_day = DateTime.to_date(from)
    last_day = DateTime.to_date(DateTime.add(to, -1, :second))

    Repo.one(
      from d in AdSpendDaily,
        where:
          d.ad_ad_id == ^ad_ad_id and
            d.day >= ^first_day and
            d.day <= ^last_day,
        select: coalesce(sum(d.amount_micros), 0)
    )
    |> to_amount()
  end

  @doc "Rebuilds the daily rollup from the ledger. The ledger is authoritative."
  @spec rebuild_rollup() :: {:ok, non_neg_integer()}
  def rebuild_rollup do
    Repo.delete_all(AdSpendDaily)

    totals =
      Repo.all(
        from l in AdSpendLedger,
          group_by: [l.ad_ad_id, l.ad_campaign_id, l.adp_id, type(l.occurred_at, :date)],
          select:
            {l.ad_ad_id, l.ad_campaign_id, l.adp_id, type(l.occurred_at, :date),
             sum(l.amount_micros)}
      )

    Enum.each(totals, fn {ad_ad_id, campaign_id, adp_id, day, micros} ->
      micros = to_micros_int(micros)

      %AdSpendDaily{}
      |> AdSpendDaily.changeset(%{
        ad_ad_id: ad_ad_id,
        ad_campaign_id: campaign_id,
        adp_id: adp_id,
        day: day,
        amount_micros: micros
      })
      |> Repo.insert!()
    end)

    {:ok, length(totals)}
  end

  # --- internals -------------------------------------------------------------

  defp fetch_cap(ad_ad_id, adp_id, day) do
    case cap(ad_ad_id, adp_id, day) do
      nil -> {:error, :no_budget}
      cap -> {:ok, cap}
    end
  end

  # A reservation without a publisher cannot be scoped, so it is refused rather than
  # trusted.
  defp require_publisher!(nil), do: {:error, :missing_adp_id}
  defp require_publisher!(_adp_id), do: :ok

  # The conditional UPDATE is the budget check: it only matches while enough budget
  # remains, and returns 0 rows when it does not. The arithmetic has to be a
  # fragment: Ecto's query DSL has no arithmetic operators.
  defp increment_reserved(cap, amount_micros) do
    query =
      from c in AdBudgetDailyCap,
        where: c.id == ^cap.id,
        where: fragment("cap_micros - spent_micros - reserved_micros >= ?", ^amount_micros)

    # update_all/2 returns {count, result}; the count is what says whether the
    # conditional matched
    {count, _result} = Repo.update_all(query, inc: [reserved_micros: amount_micros])

    if count == 1, do: :ok, else: {:error, :insufficient_budget}
  end

  defp insert_reservation(attrs, amount_micros, day) do
    attrs =
      attrs
      |> Map.put(:amount_micros, amount_micros)
      |> Map.put(:day, day)
      |> Map.put_new(:expires_at, expiry())

    %AdSpendReservation{}
    |> AdSpendReservation.changeset(attrs)
    |> Repo.insert()
  end

  defp expiry do
    DateTime.utc_now()
    |> DateTime.add(reservation_ttl_seconds(), :second)
    |> DateTime.truncate(:microsecond)
  end

  # The publisher is part of the lookup so a track id from one publisher can never
  # commit another publisher's hold.
  defp find_reservation(attrs) do
    request_id = Map.get(attrs, :request_id)
    track_id = Map.get(attrs, :track_id)
    adp_id = Map.get(attrs, :adp_id)

    cond do
      is_binary(request_id) and is_binary(track_id) ->
        Repo.get_by(AdSpendReservation,
          request_id: request_id,
          track_id: track_id,
          adp_id: adp_id
        )

      is_binary(track_id) ->
        query = from r in AdSpendReservation, where: r.track_id == ^track_id
        query = if is_binary(adp_id), do: where(query, [r], r.adp_id == ^adp_id), else: query
        Repo.one(from q in query, order_by: [desc: q.id], limit: 1)

      is_binary(request_id) ->
        query = from r in AdSpendReservation, where: r.request_id == ^request_id
        query = if is_binary(adp_id), do: where(query, [r], r.adp_id == ^adp_id), else: query
        Repo.one(from q in query, order_by: [desc: q.id], limit: 1)

      true ->
        nil
    end
  end

  defp move_reserved_to_spent(ad_ad_id, amount_micros, reservation) do
    day = reservation.day || DateTime.to_date(reservation.inserted_at)

    query =
      from c in AdBudgetDailyCap,
        where: c.ad_ad_id == ^ad_ad_id and c.adp_id == ^reservation.adp_id and c.day == ^day

    {_count, _result} =
      Repo.update_all(query,
        inc: [spent_micros: amount_micros, reserved_micros: -amount_micros]
      )

    # If the cap row is gone — the budget was reset between serving and the
    # impression — there is nothing to increment, and that is fine: the ledger row
    # written alongside is the durable record, and a reconciliation can rebuild the
    # totals from it.
    :ok
  end

  defp release_reserved(ad_ad_id, amount_micros, day, adp_id) do
    query =
      from c in AdBudgetDailyCap,
        where: c.ad_ad_id == ^ad_ad_id and c.day == ^day

    query = if is_binary(adp_id), do: where(query, [c], c.adp_id == ^adp_id), else: query

    Repo.update_all(query, inc: [reserved_micros: -amount_micros])

    :ok
  end

  # Upserts the day's total. The ledger remains authoritative; this is a cache that can
  # be rebuilt from it, so a failure here would be a reporting problem rather than a
  # money one.
  defp roll_up(attrs, amount_micros, day) do
    day = day || occurred_day(attrs)
    ad_ad_id = Map.get(attrs, :ad_ad_id)

    case Repo.get_by(AdSpendDaily, ad_ad_id: ad_ad_id, day: day) do
      nil ->
        %AdSpendDaily{}
        |> AdSpendDaily.changeset(%{
          ad_ad_id: ad_ad_id,
          ad_campaign_id: Map.get(attrs, :ad_campaign_id),
          adp_id: Map.get(attrs, :adp_id),
          day: day,
          amount_micros: amount_micros,
          currency: Map.get(attrs, :currency) || @default_currency
        })
        |> Repo.insert()

      existing ->
        Repo.update_all(
          from(d in AdSpendDaily, where: d.id == ^existing.id),
          inc: [amount_micros: amount_micros]
        )
    end
  end

  defp occurred_day(attrs) do
    case Map.get(attrs, :occurred_at) do
      %DateTime{} = at -> DateTime.to_date(at)
      %Date{} = at -> at
      _ -> today()
    end
  end

  defp add_spent(ad_ad_id, amount_micros, day, _attrs) do
    Repo.update_all(
      from(c in AdBudgetDailyCap, where: c.ad_ad_id == ^ad_ad_id and c.day == ^day),
      inc: [spent_micros: amount_micros]
    )

    :ok
  end

  defp write_ledger(attrs, amount_micros, reservation_id, day \\ nil) do
    insert_ledger!(attrs, amount_micros, reservation_id)
    roll_up(attrs, amount_micros, day)
    :ok
  end

  defp insert_ledger!(attrs, amount_micros, reservation_id) do
    %AdSpendLedger{}
    |> AdSpendLedger.changeset(ledger_attrs(attrs, amount_micros, reservation_id))
    |> Repo.insert!()
  end

  defp ledger_attrs(attrs, amount_micros, reservation_id) do
    %{
      ad_ad_id: Map.get(attrs, :ad_ad_id),
      ad_campaign_id: Map.get(attrs, :ad_campaign_id),
      adp_id: Map.get(attrs, :adp_id),
      slot_id: Map.get(attrs, :slot_id),
      request_id: Map.get(attrs, :request_id),
      track_id: Map.get(attrs, :track_id),
      reservation_id: reservation_id,
      source_id: Map.get(attrs, :source_id),
      amount_micros: amount_micros,
      currency: Map.get(attrs, :currency) || @default_currency,
      kind: Map.get(attrs, :kind) || :impression,
      occurred_at: Map.get(attrs, :occurred_at) || DateTime.utc_now()
    }
  end
end
