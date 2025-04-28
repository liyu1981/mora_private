defmodule Mora.Repo.AdRepo do
  use Ecto.Schema
  import Ecto.Changeset

  alias Mora.Fields.EncryptedBinary

  schema "ad_repo" do
    field :description, :string

    field :pg_database_name, :string
    field :pg_database_user, :string
    field :pg_database_password, EncryptedBinary

    field :ch_database_name, :string
    field :ch_database_user, :string
    field :ch_database_password, EncryptedBinary

    field :last_migrate_time, :utc_datetime

    timestamps()
  end

  @doc false
  def changeset(ad_repo, attrs) do
    ad_repo
    |> cast(attrs, [
      :description,
      :pg_database_name,
      :pg_database_user,
      :pg_database_password,
      :ch_database_name,
      :ch_database_user,
      :ch_database_password,
      :last_migrate_time
    ])
    |> validate_required([
      :id,
      :pg_database_name,
      :pg_database_user,
      :pg_database_password,
      :ch_database_name,
      :ch_database_user,
      :ch_database_password
    ])
  end
end
