defmodule Mora.Manager.Report do
  @moduledoc """
  The metrics an advertiser reads: spend, delivery, and the rates derived from them.

  Spend and paid-event counts come from **Postgres only** — the daily rollup
  (`ad_spend_daily`) for money and the authoritative ledger (`ad_spend_ledger`) for
  counts by kind. ClickHouse is never read here: it is eventually consistent, and a
  reporting number that disagrees with what the ledger charged is worse than no
  number. Raw fired events (impressions that never became spend, unattributed
  clicks) are analytics, not billing, and belong to the ClickHouse-backed reporting
  planned in `docs/ads-manager-plan.md` M2.

  Two invariants:

    * every query is scoped to `adp_id`; a tenant sees only its own numbers
    * every division is guarded — a zero denominator yields `nil`, never an
      exception or an infinity that a chart will happily render

  The response carries a freshness watermark: the rollup is a cache of the ledger,
  and on a fresh database it starts empty while the ledger already has history. The
  watermark makes that visible instead of quietly under-reporting.
  """

  import Ecto.Query

  alias Mora.Budget
  alias Mora.Fields.Enums.SpendKind
  alias Mora.Repo
  alias Mora.Repo.AdCampaign
  alias Mora.Repo.AdSpendDaily
  alias Mora.Repo.AdSpendLedger

  @max_window_days 90
  @default_window_days 7

  @doc "The longest window a report may ask for, in days."
  def max_window_days, do: @max_window_days

  @doc "The window used when the caller names none."
  def default_window_days, do: @default_window_days

  @type window :: %{from: DateTime.t(), to: DateTime.t()}

  @doc """
  Builds the time window from user input.

  Accepts ISO8601 date or datetime strings (or `nil` for the default window, the
  last `default_window_days()` days ending now). Refuses a window longer than
  `max_window_days()` so a single request cannot ask for a full-table scan, and a
  reversed window so a typo does not silently return nothing.
  """
  @spec parse_window(String.t() | nil, String.t() | nil) :: {:ok, window()} | {:error, term()}
  def parse_window(from_param, to_param) do
    to = parse_time(to_param) || DateTime.utc_now()
    from = parse_time(from_param) || DateTime.add(to, -@default_window_days * 86_400, :second)

    cond do
      DateTime.compare(from, to) == :gt ->
        {:error, {:invalid_window, "from must be before to"}}

      DateTime.diff(to, from, :day) > @max_window_days ->
        {:error,
         {:invalid_window,
          "window may not exceed #{@max_window_days} days; use the reporting export for longer ranges"}}

      true ->
        {:ok, %{from: from, to: to}}
    end
  end

  @doc """
  The tenant-wide headline numbers for a window.

  Returns spend (from the rollup), event counts by kind (from the ledger), derived
  rates, today's budget position across the tenant's ads, and the freshness
  watermark.
  """
  @spec summary(String.t(), window()) :: map()
  def summary(adp_id, %{from: from, to: to}) do
    spend_micros = total_spend(adp_id, from, to)
    counts = event_counts(adp_id, from, to)

    %{
      window: %{from: from, to: to},
      currency: "USD",
      spend_micros: spend_micros,
      spend: Budget.to_amount(spend_micros),
      events: counts,
      rates: rates(counts, spend_micros),
      budget_today: budget_totals(adp_id),
      freshness: freshness(adp_id)
    }
  end

  @doc """
  Per-campaign breakdown for a window, joined with campaign names and capped by
  spend so the list an operator sees is bounded.
  """
  @spec by_campaign(String.t(), window(), pos_integer()) :: [map()]
  def by_campaign(adp_id, %{from: from, to: to}, limit \\ 100) do
    spend = spend_by(adp_id, from, to, :ad_campaign_id)
    counts = counts_by(adp_id, from, to, :ad_campaign_id)
    names = campaign_names(adp_id)

    merge_breakdown(spend, counts, names, limit)
  end

  @doc """
  Per-ad breakdown for a window. Ads with no campaign attribution are still
  reported — dropping them would hide exactly the spend an operator is hunting.
  """
  @spec by_ad(String.t(), window(), pos_integer()) :: [map()]
  def by_ad(adp_id, %{from: from, to: to}, limit \\ 100) do
    spend = spend_by(adp_id, from, to, :ad_ad_id)
    counts = counts_by(adp_id, from, to, :ad_ad_id)

    merge_breakdown(spend, counts, %{}, limit)
  end

  @doc """
  A daily time series for the window: spend per day (rollup) and event counts per
  day (ledger), merged onto a dense day axis so a chart has no holes to special-case.
  """
  @spec series(String.t(), window()) :: [map()]
  def series(adp_id, %{from: from, to: to}) do
    first_day = DateTime.to_date(from)
    last_day = DateTime.to_date(DateTime.add(to, -1, :second))

    spend =
      Repo.all(
        from d in AdSpendDaily,
          where: d.adp_id == ^adp_id and d.day >= ^first_day and d.day <= ^last_day,
          group_by: d.day,
          order_by: [asc: d.day],
          select: {d.day, sum(d.amount_micros)}
      )
      |> Map.new(fn {day, micros} -> {day, micros} end)

    counts =
      Repo.all(
        from l in AdSpendLedger,
          where: l.adp_id == ^adp_id and l.occurred_at >= ^from and l.occurred_at <= ^to,
          group_by: [type(l.occurred_at, :date), l.kind],
          select: {type(l.occurred_at, :date), l.kind, count()}
      )
      |> Enum.group_by(fn {day, _kind, _count} -> day end, fn {_day, kind, count} ->
        {count_key(kind), count}
      end)
      |> Map.new(fn {day, entries} -> {day, Map.new(entries)} end)

    Date.range(first_day, last_day)
    |> Enum.map(fn day ->
      day_counts = default_counts() |> Map.merge(Map.get(counts, day, %{}))
      micros = spend |> Map.get(day, 0) |> Budget.to_micros_int()

      %{
        day: day,
        spend_micros: micros,
        spend: Budget.to_amount(micros),
        events: day_counts,
        rates: rates(day_counts, micros)
      }
    end)
  end

  ## Queries

  defp total_spend(adp_id, from, to) do
    Repo.one(
      from d in AdSpendDaily,
        where:
          d.adp_id == ^adp_id and d.day >= ^DateTime.to_date(from) and
            d.day <= ^DateTime.to_date(to),
        select: coalesce(sum(d.amount_micros), 0)
    )
    |> Budget.to_micros_int()
  end

  defp event_counts(adp_id, from, to) do
    Repo.all(
      from l in AdSpendLedger,
        where: l.adp_id == ^adp_id and l.occurred_at >= ^from and l.occurred_at <= ^to,
        group_by: l.kind,
        select: {l.kind, count()}
    )
    |> Enum.reduce(default_counts(), fn {kind, count}, acc ->
      Map.put(acc, count_key(kind), count)
    end)
  end

  defp spend_by(adp_id, from, to, field) do
    Repo.all(
      from d in AdSpendDaily,
        where:
          d.adp_id == ^adp_id and d.day >= ^DateTime.to_date(from) and
            d.day <= ^DateTime.to_date(to),
        group_by: field(d, ^field),
        select: {field(d, ^field), sum(d.amount_micros)}
    )
    |> Map.new(fn {id, micros} -> {id, Budget.to_micros_int(micros)} end)
  end

  defp counts_by(adp_id, from, to, field) do
    Repo.all(
      from l in AdSpendLedger,
        where: l.adp_id == ^adp_id and l.occurred_at >= ^from and l.occurred_at <= ^to,
        group_by: [field(l, ^field), l.kind],
        select: {field(l, ^field), l.kind, count()}
    )
    |> Enum.group_by(fn {id, _kind, _count} -> id end, fn {_id, kind, count} ->
      {count_key(kind), count}
    end)
    |> Map.new(fn {id, entries} -> {id, Map.new(entries)} end)
  end

  defp campaign_names(adp_id) do
    Repo.all(from c in AdCampaign, where: c.adp_id == ^adp_id, select: {c.ad_campaign_id, c.name})
    |> Map.new()
  end

  defp merge_breakdown(spend, counts, names, limit) do
    ids = MapSet.new(Map.keys(spend)) |> MapSet.union(MapSet.new(Map.keys(counts)))

    ids
    |> Enum.map(fn id ->
      events = default_counts() |> Map.merge(Map.get(counts, id, %{}))
      micros = Map.get(spend, id, 0)

      %{
        id: id,
        name: Map.get(names, id),
        spend_micros: micros,
        spend: Budget.to_amount(micros),
        events: events,
        rates: rates(events, micros)
      }
    end)
    |> Enum.sort_by(& &1.spend_micros, :desc)
    |> Enum.take(limit)
  end

  # Today's budget position across the tenant's ads: what is capped, what is spent,
  # what is held. Sourced from the cap rows, which the ledger keeps current in the
  # same transaction as every spend, so this is consistent by construction.
  defp budget_totals(adp_id) do
    day = Budget.today()

    %{cap: cap, spent: spent, reserved: reserved} =
      Repo.one(
        from c in Mora.Repo.AdBudgetDailyCap,
          where: c.adp_id == ^adp_id and c.day == ^day,
          select: %{
            cap: coalesce(sum(c.cap_micros), 0),
            spent: coalesce(sum(c.spent_micros), 0),
            reserved: coalesce(sum(c.reserved_micros), 0)
          }
      ) || %{cap: 0, spent: 0, reserved: 0}

    cap = Budget.to_micros_int(cap)
    spent = Budget.to_micros_int(spent)
    reserved = Budget.to_micros_int(reserved)

    %{
      day: day,
      cap_micros: cap,
      spent_micros: spent,
      reserved_micros: reserved,
      available_micros: max(cap - spent - reserved, 0),
      utilization: safe_ratio(spent, cap)
    }
  end

  # The rollup is a cache of the ledger. When the ledger has activity the rollup has
  # not absorbed, the money numbers under-report; the watermark says so.
  defp freshness(adp_id) do
    rollup_through =
      Repo.one(from d in AdSpendDaily, where: d.adp_id == ^adp_id, select: max(d.day))

    ledger_through =
      Repo.one(from l in AdSpendLedger, where: l.adp_id == ^adp_id, select: max(l.occurred_at))

    ledger_day =
      case ledger_through do
        nil -> nil
        %DateTime{} = at -> DateTime.to_date(at)
      end

    %{
      rollup_through: rollup_through,
      ledger_through: ledger_through,
      under_reported:
        not is_nil(ledger_day) and
          (is_nil(rollup_through) or Date.compare(rollup_through, ledger_day) == :lt)
    }
  end

  ## Rates
  #
  # Every division is guarded: a zero denominator is nil, not 0 and not an error.
  # A campaign with one impression and no clicks has an undefined CTR, and showing
  # 0.0 would be a lie a chart would render with confidence.

  defp rates(events, spend_micros) do
    spend = Budget.to_amount(spend_micros)

    %{
      ctr: safe_ratio(events.clicks, events.impressions),
      cvr: safe_ratio(events.actions, events.clicks),
      cpc: safe_ratio(spend, events.clicks),
      cpa: safe_ratio(spend, events.actions),
      cpm: safe_ratio(spend * 1000, events.impressions)
    }
  end

  defp safe_ratio(_numerator, 0), do: nil
  defp safe_ratio(_numerator, nil), do: nil

  defp safe_ratio(numerator, denominator) do
    numerator / denominator
  end

  ## Helpers

  defp default_counts, do: %{impressions: 0, clicks: 0, actions: 0, adjustments: 0}

  # The ledger's kind is singular (`:impression`); the report's count keys are
  # plural to read naturally in a response (`events.impressions`). The mapping is
  # explicit rather than derived because the two vocabularies genuinely differ, and
  # an unmapped kind lands under `:other` rather than silently overwriting a key.
  @kind_to_count_key %{
    impression: :impressions,
    click: :clicks,
    action: :actions,
    adjustment: :adjustments
  }

  defp count_key(kind) when is_atom(kind), do: Map.get(@kind_to_count_key, kind, :other)

  defp count_key(kind) when is_integer(kind) do
    # load/1 returns {:ok, atom} for every integer, mapping unknown ones to nil
    case SpendKind.load(kind) do
      {:ok, nil} -> :other
      {:ok, atom} -> count_key(atom)
    end
  end

  defp count_key(_other), do: :other

  defp parse_time(nil), do: nil

  defp parse_time(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _offset} -> dt
      _ -> parse_date(value)
    end
  end

  defp parse_date(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> DateTime.new!(date, ~T[00:00:00])
      _ -> nil
    end
  end
end
