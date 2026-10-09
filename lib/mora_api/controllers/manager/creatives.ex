defmodule MoraApi.Controllers.Manager.Creatives do
  @moduledoc """
  Creatives: the content an ad renders.

  A creative is the one entity whose `status` an update may set: it has no flight
  to pause, it is content rather than delivery. Its spec is where keyword and
  category recall terms live, so every update re-projects the ads that use it.
  """

  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias Mora.Campaigns
  alias MoraApi.Controllers.Manager
  alias MoraApi.Controllers.ManagerSchemas

  tags(["manager", "creatives"])

  operation :index,
    summary: "List the publisher's creatives",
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
      ok: {"creatives", "application/json", ManagerSchemas.CreativeList}
    ]

  def index(conn, params) do
    creatives =
      conn
      |> Manager.tenant!()
      |> Campaigns.list_creatives(params)
      |> Enum.map(&Manager.render_entity/1)

    Manager.respond(conn, {:ok, creatives})
  end

  operation :show,
    summary: "Fetch one creative",
    parameters: [id: [in: :path, type: :string, description: "creative id"]],
    responses: [
      ok: {"creative", "application/json", ManagerSchemas.Creative},
      not_found: {"no such creative for this publisher", "application/json", ManagerSchemas.Error}
    ]

  def show(conn, %{"id" => id}) do
    case Campaigns.get_creative(Manager.tenant!(conn), id) do
      nil -> Manager.respond(conn, {:error, :not_found})
      creative -> Manager.respond(conn, {:ok, Manager.render_entity(creative)})
    end
  end

  operation :create,
    summary: "Create a creative",
    request_body: {"creative attributes", "application/json", ManagerSchemas.CreativeCreate},
    responses: [
      created: {"creative", "application/json", ManagerSchemas.Creative},
      unprocessable_entity: {"validation failed", "application/json", ManagerSchemas.Error}
    ]

  def create(conn, %{} = params) do
    Manager.idempotent_create(conn, "creative", fn ->
      case Campaigns.create_creative(Manager.tenant!(conn), params, actor: Manager.actor!(conn)) do
        {:ok, creative} -> {:ok, Manager.render_entity(creative), :created}
        error -> error
      end
    end)
  end

  operation :update,
    summary: "Update a creative",
    parameters: [id: [in: :path, type: :string, description: "creative id"]],
    request_body: {"creative attributes", "application/json", ManagerSchemas.CreativeUpdate},
    responses: [
      ok: {"creative", "application/json", ManagerSchemas.Creative},
      not_found:
        {"no such creative for this publisher", "application/json", ManagerSchemas.Error},
      conflict: {"stale write", "application/json", ManagerSchemas.Error},
      unprocessable_entity: {"validation failed", "application/json", ManagerSchemas.Error},
      service_unavailable:
        {"the change was rolled back", "application/json", ManagerSchemas.Error}
    ]

  def update(conn, %{"id" => id} = params) do
    params = Map.delete(params, "id")

    case Campaigns.update_creative(Manager.tenant!(conn), id, params, actor: Manager.actor!(conn)) do
      {:ok, creative} -> Manager.respond(conn, {:ok, Manager.render_entity(creative)})
      error -> Manager.respond(conn, error)
    end
  end
end
