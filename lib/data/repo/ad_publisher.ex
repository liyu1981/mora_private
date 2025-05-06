defmodule Mora.Repo.AdPublisher do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:adp_id, :string, []}
  schema "ad_publisher" do
    field :name, :string
    field :description, :string
    field :enabled, :boolean, default: true

    timestamps()
  end

  @doc false
  def changeset(ad_publisher, attrs) do
    ad_publisher
    |> cast(attrs, [:adp_id, :name, :description, :enabled])
    |> validate_required([:adp_id, :enabled])
    |> unique_constraint(:adp_id)
  end
end
