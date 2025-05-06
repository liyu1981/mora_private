defmodule Mora.Repo.Migrations.CreateCampaignTable do
  use Ecto.Migration

  def change do
    alter table(:ad_publisher) do
      add :enabled, :boolean, default: true
    end

    create table(:ad_account, primary_key: false) do
      add :ad_account_id, :string, primary_key: true
      add :adp_id, references(:ad_publisher, column: :adp_id, type: :string, on_delete: :nothing)
      add :name, :string
      add :status, :integer, default: 0
      add :currency, :string
      add :timezone, :string

      timestamps()
    end

     create table(:ad_campaign, primary_key: false) do
       add :ad_campaign_id, :string, primary_key: true
       add :adp_id, references(:ad_publisher, column: :adp_id, type: :string, on_delete: :nothing)
       add :ad_account_id, references(:ad_account, column: :ad_account_id, type: :string, on_delete: :nothing)
       add :name, :string
       add :objective, :string
       add :status, :integer, default: 0
       add :placement, :map, default: %{}, null: false
       add :audience_target, :map, default: %{}, null: false

       timestamps()
     end

     create table(:ad_creative, primary_key: false) do
      add :ad_creative_id, :string, primary_key: true
      add :adp_id, references(:ad_publisher, column: :adp_id, type: :string, on_delete: :nothing)
      add :ad_account_id, references(:ad_account, column: :ad_account_id, type: :string, on_delete: :nothing)
      add :name, :string
      add :status, :integer, default: 0
      add :creative_spec, :map, default: %{}, null: false

      timestamps()
    end

    create table(:ad_ad, primary_key: false) do
      add :ad_ad_id, :string, primary_key: true
      add :cid, references(:ad_campaign, column: :ad_campaign_id, type: :string, on_delete: :nothing)
      add :adp_id, references(:ad_publisher, column: :adp_id, type: :string, on_delete: :nothing)
      add :status, :integer, default: 0
      add :landing_spec, :map, default: %{}, null: false
      add :budget, :map, default: %{}, null: false
      add :cost_model, :integer, default: 0
      add :schedule, :map, default: %{}, null: false
      add :creative_id, references(:ad_creative, column: :ad_creative_id, type: :string, on_delete: :nothing)

      timestamps()
    end

  end
end
