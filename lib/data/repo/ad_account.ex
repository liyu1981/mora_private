defmodule Mora.Repo.AdAccount do
  use Ecto.Schema

  import Ecto.Changeset

  alias Mora.Fields.Enums.ActiveStatus

  @primary_key {:ad_account_id, :string, []}
  schema "ad_account" do
    field :name, :string
    field :status, Mora.Fields.Enums.ActiveStatus, default: :active
    field :currency, :string
    field :timezone, :string

    belongs_to :publisher, Mora.Repo.AdPublisher,
      references: :adp_id,
      type: :string,
      foreign_key: :adp_id

    timestamps()
  end

  def changeset(ad_account, attrs) do
    ad_account
    |> cast(attrs, [:ad_account_id, :adp_id, :name, :status, :currency, :timezone])
    |> validate_required([:ad_account_id, :adp_id])
    |> validate_inclusion(:status, ActiveStatus.values())
  end
end
