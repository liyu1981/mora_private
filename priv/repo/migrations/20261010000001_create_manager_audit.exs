defmodule Mora.Repo.Migrations.CreateManagerAudit do
  use Ecto.Migration

  @moduledoc """
  Who changed what in the ads manager, and when.

  Budget and status changes are money decisions: a campaign paused at 02:00 or a
  cap raised during an incident needs an answerable "who did this", which the
  ledger alone cannot give — it records what was spent, not what was decided.

  Written in the same transaction as the mutation it describes, so an audit row
  and its change exist together or not at all. `changes` is a JSONB diff of the
  fields that moved, not a full row dump: enough to answer the question, without
  becoming a second copy of the data to secure and rotate.
  """

  def change do
    create table(:ad_manager_audit) do
      add :adp_id, :string, null: false
      # who: the token's source_id for API writes, "manager-ui" for the LiveViews
      add :actor, :string, null: false
      # what kind of change: create / update / pause / resume / archive / set_budget
      add :action, :string, null: false
      # which entity: account / campaign / creative / ad
      add :entity_type, :string, null: false
      add :entity_id, :string, null: false
      # field => {old, new} for updates; the new values for creates
      add :changes, :map, null: false, default: %{}

      timestamps(updated_at: false)
    end

    # the read path: recent activity for a publisher, and an entity's history
    create index(:ad_manager_audit, [:adp_id, :inserted_at])
    create index(:ad_manager_audit, [:entity_type, :entity_id])
  end
end
