defmodule Mora.ChRepo.Migrations.AddSourceIdSinglecxr do
  use Ecto.Migration

  def change do
    alter table(:signal_cxr) do
      # source_id is for which source the event is coming from, could be pixel/app etc
      add :source_id, :string, default: ""
    end
  end
end
