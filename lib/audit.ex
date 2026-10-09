defmodule Mora.Audit do
  @moduledoc """
  The ads manager's audit trail: what changed, who changed it, when.

  Two rules:

    * **A write is audited in the same transaction as the change it describes.**
      `record/1` inserts into the current transaction, so an audit row and its
      change exist together or not at all — no change without a trace, no trace
      without a change.
    * **The diff is the fields that moved, not a copy of the row.** Enough to
      answer "who raised this cap, and from what", without becoming a second
      copy of the data to secure, rotate and delete.

  `actor` is the token's `source_id` for API writes and `"manager-ui"` for the
  LiveViews: it identifies the path, not a human, because the system has no user
  model yet. That is a stated limitation, not an oversight — a real operator
  identity is the next step after this table exists to receive it.
  """

  import Ecto.Query

  alias Mora.Repo
  alias Mora.Repo.AdManagerAudit

  @default_limit 100
  @max_limit 500

  @doc """
  Records one mutation in the current transaction.

  Must be called inside a `Repo.transaction/1` — that is the point. The changes
  map is `field => [old, new]` for updates and the new values for creates; keys
  are stringified because the column is JSONB.
  """
  @spec record(map()) :: {:ok, AdManagerAudit.t()} | {:error, Ecto.Changeset.t()}
  def record(attrs) do
    %AdManagerAudit{}
    |> AdManagerAudit.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  A publisher's recent activity, newest first.

  Optionally narrowed to one entity (`entity_type` + `entity_id`), which is an
  entity's full history — the answer to "what happened to this campaign".
  """
  @spec list(String.t(), map()) :: [AdManagerAudit.t()]
  def list(adp_id, filters \\ %{}) do
    limit = clamp_limit(Map.get(filters, :limit) || Map.get(filters, "limit"))

    AdManagerAudit
    |> where([a], a.adp_id == ^adp_id)
    |> where_entity(filters)
    |> order_by([a], desc: a.inserted_at, desc: a.id)
    |> limit(^limit)
    |> Repo.all()
  end

  defp where_entity(query, %{entity_type: type, entity_id: id}) do
    where(query, [a], a.entity_type == ^type and a.entity_id == ^id)
  end

  defp where_entity(query, %{"entity_type" => type, "entity_id" => id}) do
    where(query, [a], a.entity_type == ^type and a.entity_id == ^id)
  end

  defp where_entity(query, _filters), do: query

  defp clamp_limit(limit) when is_integer(limit), do: min(max(limit, 1), @max_limit)

  defp clamp_limit(limit) when is_binary(limit) do
    case Integer.parse(limit) do
      {n, ""} -> clamp_limit(n)
      _ -> @default_limit
    end
  end

  defp clamp_limit(_other), do: @default_limit

  @doc """
  The diff between two states, as `field => [old, new]` for the fields that
  changed. Atoms become strings on the way out because the column is JSONB.
  """
  @spec diff(map(), map()) :: map()
  def diff(before, updated) do
    fields =
      (Map.keys(before) ++ Map.keys(updated))
      |> Enum.uniq()
      |> Enum.reject(&(&1 in [:__meta__, :__struct__]))

    Enum.reduce(fields, %{}, fn field, acc ->
      old = Map.get(before, field)
      new = Map.get(updated, field)

      if old == new do
        acc
      else
        Map.put(acc, Atom.to_string(field), [encode(old), encode(new)])
      end
    end)
  end

  defp encode(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
  defp encode(%NaiveDateTime{} = dt), do: NaiveDateTime.to_iso8601(dt)
  defp encode(value) when is_atom(value) and not is_nil(value), do: Atom.to_string(value)
  defp encode(value), do: value

  @doc """
  Encodes one value for the JSONB `changes` column: datetimes as ISO8601, atoms
  as strings, everything else as-is.
  """
  def encode_value(value), do: encode(value)
end
