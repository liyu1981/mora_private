defmodule Mora.Repo.Migrations.CreateAdUserSegment do
  use Ecto.Migration

  @moduledoc """
  First-party audience segment membership.

  A user belongs to an arbitrary set of segments, so membership is a table keyed by
  `(adp_id, user_id, segment_id)` rather than a column. `expires_at` is nullable: a
  `nil` membership does not lapse. The `(adp_id, segment_id)` index backs "who is in
  this segment" and the user lookup is covered by the primary key.
  """

  def change do
    create table(:ad_user_segment, primary_key: false) do
      add :adp_id, :string, null: false, primary_key: true
      add :user_id, :string, null: false, primary_key: true
      add :segment_id, :string, null: false, primary_key: true
      add :expires_at, :utc_datetime

      timestamps()
    end

    create index(:ad_user_segment, [:adp_id, :segment_id])
  end
end
