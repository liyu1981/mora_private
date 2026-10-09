defmodule Mora.Repo.AdManagerAudit do
  @moduledoc """
  One row per ads-manager mutation: who changed which entity, and what moved.

  Written by `Mora.Audit` in the same transaction as the change itself.
  """

  use Ecto.Schema

  @derive {Inspect, except: [:__meta__]}
  schema "ad_manager_audit" do
    field :adp_id, :string
    field :actor, :string
    field :action, :string
    field :entity_type, :string
    field :entity_id, :string
    # field => [old, new] for updates; the new values for creates. JSONB, so the
    # keys arrive back as strings.
    field :changes, :map, default: %{}

    timestamps(updated_at: false)
  end

  def changeset(entry, attrs) do
    entry
    |> Ecto.Changeset.cast(attrs, [
      :adp_id,
      :actor,
      :action,
      :entity_type,
      :entity_id,
      :changes
    ])
    |> Ecto.Changeset.validate_required([
      :adp_id,
      :actor,
      :action,
      :entity_type,
      :entity_id
    ])
  end
end
