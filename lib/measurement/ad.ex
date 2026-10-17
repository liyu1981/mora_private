defmodule Mora.Measurement.Ad do
  @moduledoc """
  Spend and bid lookups used by pacing.

  Backed by the authoritative Postgres ledger (see `Mora.Budget`); ClickHouse is not
  read here, because it is eventually consistent and a pacing decision that lags is
  a pacing decision that is wrong.
  """

  import Ecto.Query

  alias Mora.Budget
  alias Mora.Repo
  alias Mora.Repo.AdSpendLedger

  @doc """
  The ad's current base bid for a cost basis.

  Read from the ledger's most recent entry of that kind, so a campaign's bid can
  track how it has actually been performing. With no history the bid is 0, which
  means pacing has nothing to scale and the ad is withheld until it has served once.
  """
  @spec query_current_bid(String.t(), atom()) :: float()
  def query_current_bid(ad_ad_id, cost_basis) when is_binary(ad_ad_id) do
    kind = kind_for(cost_basis)

    Repo.one(
      from l in AdSpendLedger,
        where: l.ad_ad_id == ^ad_ad_id and l.kind == ^kind,
        order_by: [desc: l.occurred_at],
        limit: 1,
        select: l.amount_micros
    )
    |> case do
      nil -> 0.0
      micros -> Budget.to_amount(micros)
    end
  rescue
    _ -> 0.0
  end

  def query_current_bid(_ad_ad_id, _cost_basis), do: 0.0

  @doc """
  How much the ad has spent inside the flight window.

  Reads the daily rollup, not the ledger. Pacing runs on every paced bid and the ledger
  is append-only and never truncated, so summing it there would get slower forever. A
  flight window is day-aligned in practice, which is what the rollup stores.

  Per-slot pacing is not supported by the rollup, so a caller that passes a `slot_id`
  falls back to the ledger. That keeps the slow path available without making every
  request pay for it.
  """
  @spec query_spent(String.t() | nil, String.t() | nil, map()) :: float()
  def query_spent(ad_ad_id, slot_id, time_range) when is_binary(ad_ad_id) do
    if is_binary(slot_id) do
      sum_ledger(ad_ad_id, slot_id, time_range)
    else
      Budget.spent_between(ad_ad_id, time_range.from, time_range.to)
    end
  end

  def query_spent(_ad_ad_id, _slot_id, _time_range), do: 0.0

  defp sum_ledger(ad_ad_id, slot_id, %{from: from, to: to}) do
    Repo.one(
      from l in AdSpendLedger,
        where:
          l.ad_ad_id == ^ad_ad_id and l.slot_id == ^slot_id and
            l.occurred_at >= ^from and l.occurred_at <= ^to,
        select: coalesce(sum(l.amount_micros), 0)
    )
    |> Budget.to_amount()
  rescue
    _ -> 0.0
  end

  # OCPM is billed per impression; only the optimization target is an action. So an
  # ocpm ad's base bid for pacing is the observed impression price, not an action
  # charge — the same kind CPM uses. (There is no paced ocpm today, but the mapping
  # is the one a future paced path must use.)
  defp kind_for(:ocpm), do: :impression
  defp kind_for(:cpa), do: :action
  defp kind_for(_cost_basis), do: :impression
end
