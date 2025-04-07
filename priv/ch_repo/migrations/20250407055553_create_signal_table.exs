defmodule Mora.ChRepo.Migrations.CreateSignalTable do
  use Ecto.Migration

  def change do
    create table(:signal_cxr, primary_key: false) do
      add :id, :string, primary_key: true
      add :target_id, :string, null: false
      add :type, :integer, null: false
      add :timestamp, :utc_datetime, null: false
      add :context, :"Map(String, String)"
    end
  end
end
