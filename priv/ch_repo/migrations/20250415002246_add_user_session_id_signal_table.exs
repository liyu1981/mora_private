defmodule Mora.ChRepo.Migrations.AddUserSessionIdSignalTable do
  use Ecto.Migration

  def change do
    alter table(:signal_cxr) do
      add :user_id, :string
      add :session_id, :string
    end
  end
end
