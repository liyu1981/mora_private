defmodule MoraApi.Controllers.Manager.Campaigns do
  @moduledoc """
  Campaigns: create, edit, and change the delivery status of an advertiser's
  campaigns.

  Status changes are the pause/resume/archive verbs rather than a `status` field on
  update, so a routine edit cannot restart delivery and an archived campaign cannot
  be resurrected by a PATCH. Each mutation re-projects the campaign's ads into the
  recall index in the same transaction — a pause that has not reached the index is
  not a pause.
  """

  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias Mora.Campaigns
  alias MoraApi.Controllers.Manager
  alias MoraApi.Controllers.ManagerSchemas

  tags(["manager", "campaigns"])

  operation :index,
    summary: "List the publisher's campaigns",
    parameters: [
      status: [
        in: :query,
        schema: %OpenApiSpex.Schema{type: :string, enum: ~w(active inactive archived)},
        description: "filter by status"
      ],
      account_id: [in: :query, type: :string, description: "filter by ad account"],
      limit: [in: :query, type: :integer, description: "max rows (default 50, cap 200)"]
    ],
    responses: [
      ok: {"campaigns", "application/json", ManagerSchemas.CampaignList}
    ]

  def index(conn, params) do
    campaigns =
      conn
      |> Manager.tenant!()
      |> Campaigns.list_campaigns(params)
      |> Enum.map(&Manager.render_entity/1)

    Manager.respond(conn, {:ok, campaigns})
  end

  operation :show,
    summary: "Fetch one campaign",
    parameters: [id: [in: :path, type: :string, description: "campaign id"]],
    responses: [
      ok: {"campaign", "application/json", ManagerSchemas.Campaign},
      not_found: {"no such campaign for this publisher", "application/json", ManagerSchemas.Error}
    ]

  def show(conn, %{"id" => id}) do
    case Campaigns.get_campaign(Manager.tenant!(conn), id) do
      nil -> Manager.respond(conn, {:error, :not_found})
      campaign -> Manager.respond(conn, {:ok, Manager.render_entity(campaign)})
    end
  end

  operation :create,
    summary: "Create a campaign",
    request_body: {"campaign attributes", "application/json", ManagerSchemas.CampaignCreate},
    responses: [
      created: {"campaign", "application/json", ManagerSchemas.Campaign},
      unprocessable_entity: {"validation failed", "application/json", ManagerSchemas.Error}
    ]

  def create(conn, %{} = params) do
    Manager.idempotent_create(conn, "campaign", fn ->
      case Campaigns.create_campaign(Manager.tenant!(conn), params, actor: Manager.actor!(conn)) do
        {:ok, campaign} -> {:ok, Manager.render_entity(campaign), :created}
        error -> error
      end
    end)
  end

  operation :update,
    summary: "Update a campaign (status is not settable here; use pause/resume/archive)",
    parameters: [id: [in: :path, type: :string, description: "campaign id"]],
    request_body: {"campaign attributes", "application/json", ManagerSchemas.CampaignUpdate},
    responses: [
      ok: {"campaign", "application/json", ManagerSchemas.Campaign},
      not_found:
        {"no such campaign for this publisher", "application/json", ManagerSchemas.Error},
      conflict: {"stale write", "application/json", ManagerSchemas.Error},
      unprocessable_entity: {"validation failed", "application/json", ManagerSchemas.Error},
      service_unavailable:
        {"the change was rolled back", "application/json", ManagerSchemas.Error}
    ]

  def update(conn, %{"id" => id} = params) do
    params = Map.delete(params, "id")

    case Campaigns.update_campaign(Manager.tenant!(conn), id, params, actor: Manager.actor!(conn)) do
      {:ok, campaign} -> Manager.respond(conn, {:ok, Manager.render_entity(campaign)})
      error -> Manager.respond(conn, error)
    end
  end

  operation :pause,
    summary: "pause a campaign (active/inactive → inactive)",
    parameters: [id: [in: :path, type: :string, description: "campaign id"]],
    responses: [
      ok: {"campaign", "application/json", ManagerSchemas.Campaign},
      not_found:
        {"no such campaign for this publisher", "application/json", ManagerSchemas.Error},
      conflict:
        {"the status change is not allowed from the current status", "application/json",
         ManagerSchemas.Error},
      service_unavailable:
        {"the change was rolled back", "application/json", ManagerSchemas.Error}
    ]

  def pause(conn, %{"id" => id}), do: set_status(conn, id, :pause)

  operation :resume,
    summary: "resume a campaign (inactive → active; archived is terminal)",
    parameters: [id: [in: :path, type: :string, description: "campaign id"]],
    responses: [
      ok: {"campaign", "application/json", ManagerSchemas.Campaign},
      not_found:
        {"no such campaign for this publisher", "application/json", ManagerSchemas.Error},
      conflict:
        {"the status change is not allowed from the current status", "application/json",
         ManagerSchemas.Error},
      service_unavailable:
        {"the change was rolled back", "application/json", ManagerSchemas.Error}
    ]

  def resume(conn, %{"id" => id}), do: set_status(conn, id, :resume)

  operation :archive,
    summary: "archive a campaign; archived is terminal",
    parameters: [id: [in: :path, type: :string, description: "campaign id"]],
    responses: [
      ok: {"campaign", "application/json", ManagerSchemas.Campaign},
      not_found:
        {"no such campaign for this publisher", "application/json", ManagerSchemas.Error},
      conflict:
        {"the status change is not allowed from the current status", "application/json",
         ManagerSchemas.Error},
      service_unavailable:
        {"the change was rolled back", "application/json", ManagerSchemas.Error}
    ]

  def archive(conn, %{"id" => id}), do: set_status(conn, id, :archive)

  defp set_status(conn, id, verb) do
    case Campaigns.set_campaign_status(Manager.tenant!(conn), id, verb,
           actor: Manager.actor!(conn)
         ) do
      {:ok, campaign} -> Manager.respond(conn, {:ok, Manager.render_entity(campaign)})
      error -> Manager.respond(conn, error)
    end
  end
end
