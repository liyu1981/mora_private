defmodule Mora.Repo.AdUser do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key false
  schema "ad_users" do
    field :adp_id, :string, primary_key: true
    field :user_id, :string, primary_key: true

    field :age_min, :integer
    field :age_max, :integer
    field :gender, :string
    field :location, :string
    field :language, :string
    field :device_type, :string
    field :os, :string
    field :browser, :string

    timestamps()
  end

  @doc false
  def changeset(ad_user, attrs) do
    ad_user
    |> cast(attrs, [
      :adp_id,
      :user_id,
      :age_min,
      :age_max,
      :gender,
      :location,
      :language,
      :device_type,
      :os,
      :browser
    ])
    |> validate_required([:adp_id, :user_id])
  end
end
