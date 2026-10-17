defmodule Mora.Repo.Migrations.AddLedgerEventId do
  use Ecto.Migration

  @moduledoc """
  A durable id for the event that produced a ledger row.

  Only `:action` rows use it. OCPM is billed per impression, so an action row is a
  zero-amount counter that makes realized cost per action measurable from Postgres;
  keying it on the Kafka event id makes a redelivery idempotent. Impression rows still
  get their idempotency from the reservation status and leave this null.

  The unique index is not partial: Postgres treats nulls as distinct, so the many
  impression rows without an event id do not collide with each other.
  """

  def change do
    alter table(:ad_spend_ledger) do
      add :event_id, :string
    end

    create unique_index(:ad_spend_ledger, [:adp_id, :event_id])
  end
end
