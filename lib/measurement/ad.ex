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

  Scoped to the slot when one is given, because pacing a campaign per slot is the
  point of a slot-level budget.
  """
  @spec query_spent(String.t() | nil, String.t() | nil, map()) :: float()
  def query_spent(ad_ad_id, slot_id, %{from: from, to: to}) when is_binary(ad_ad_id) do
    query =
      from l in AdSpendLedger,
        where: l.ad_ad_id == ^ad_ad_id,
        where: l.occurred_at >= ^from and l.occurred_at <= ^to

    query =
      if is_binary(slot_id) do
        from l in query, where: l.slot_id == ^slot_id
      else
        query
      end

    Repo.one(from l in query, select: coalesce(sum(l.amount_micros), 0))
    |> case do
      nil -> 0.0
      micros -> Budget.to_amount(micros)
    end
  rescue
    _ -> 0.0
  end

  def query_spent(_ad_ad_id, _slot_id, _time_range), do: 0.0

  defp kind_for(:cpa), do: :action
  defp kind_for(_cost_basis), do: :impression
end
