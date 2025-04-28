defmodule Mora.Repo.Migrations.CreateAdUserTable do
  use Ecto.Migration

  def change do
    create table(:ad_publisher, primary_key: false) do
      add :adp_id, :string, primary_key: true
      add :name, :string
      add :description, :string

      timestamps()
    end

    create table(:ad_users, primary_key: false) do
      add :adp_id, :string, null: false, primary_key: true
      add :user_id, :string, null: false, primary_key: true
      add :age_min, :integer
      add :age_max, :integer
      add :gender, :string
      add :location, :string
      add :language, :string
      add :device_type, :string
      add :os, :string
      add :browser, :string

      timestamps()
    end
  end
end
