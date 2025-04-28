defmodule Mora.ChRepo.Migrations.CreateSignalTable do
  use Ecto.Migration

  def change do
    create table(
      :signal_cxr,
      primary_key: false,
      engine: "MergeTree",
      options: [
        order_by: "tuple()"
      ]) do
      add :id, :string, null: false
      add :adp_id, :string, null: false
      add :target_id, :string, null: false
      add :type, :"Int32", null: false
      add :timestamp, :"DateTime64(3)", null: false
      add :context, :"Map(String, String)"
    end
  end
end
