defmodule MoraApi.Controllers.Manager.Ads do
  @moduledoc """
  Ads: the join of a campaign, a creative, a bid and a flight window.

  An ad carries the bid, so its budget map is validated to project into something
  the planner can actually place — the write-time counterpart of the Phase 0 fix
  that made `Mora.Planner` consume real recalled data. Status changes go through
  the pause/resume/archive verbs and re-project the ad, so a pause takes effect on
  the very next request.
  """

  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias Mora.Campaigns
  alias MoraApi.Controllers.Manager
  alias MoraApi.Controllers.ManagerSchemas

  tags(["manager", "ads"])

  operation :index,
    summary: "List the publisher's ads",
    parameters: [
      status: [
        in: :query,
        schema: %OpenApiSpex.Schema{type: :string, enum: ~w(active inactive archived)},
        description: "filter by status"
      ],
      campaign_id: [in: :query, type: :string, description: "filter by campaign"],
      limit: [in: :query, type: :integer, description: "max rows (default 50, cap 200)"]
    ],
    responses: [
      ok: {"ads", "application/json", ManagerSchemas.AdList}
    ]

  def index(conn, params) do
    ads =
      conn
      |> Manager.tenant!()
      |> Campaigns.list_ads(params)
      |> Enum.map(&Manager.render_entity/1)

    Manager.respond(conn, {:ok, ads})
  end

  operation :show,
    summary: "Fetch one ad",
    parameters: [id: [in: :path, type: :string, description: "ad id"]],
    responses: [
      ok: {"ad", "application/json", ManagerSchemas.Ad},
      not_found: {"no such ad for this publisher", "application/json", ManagerSchemas.Error}
    ]

  def show(conn, %{"id" => id}) do
    case Campaigns.get_ad(Manager.tenant!(conn), id) do
      nil -> Manager.respond(conn, {:error, :not_found})
      ad -> Manager.respond(conn, {:ok, Manager.render_entity(ad)})
    end
  end

  operation :create,
    summary: "Create an ad",
    request_body: {"ad attributes", "application/json", ManagerSchemas.AdCreate},
    responses: [
      created: {"ad", "application/json", ManagerSchemas.Ad},
      unprocessable_entity: {"validation failed", "application/json", ManagerSchemas.Error},
      service_unavailable:
        {"the change was rolled back", "application/json", ManagerSchemas.Error}
    ]

  def create(conn, %{} = params) do
    Manager.idempotent_create(conn, "ad", fn ->
      case Campaigns.create_ad(Manager.tenant!(conn), params, actor: Manager.actor!(conn)) do
        {:ok, ad} -> {:ok, Manager.render_entity(ad), :created}
        error -> error
      end
    end)
  end

  operation :update,
    summary: "Update an ad (status is not settable here; use pause/resume/archive)",
    parameters: [id: [in: :path, type: :string, description: "ad id"]],
    request_body: {"ad attributes", "application/json", ManagerSchemas.AdUpdate},
    responses: [
      ok: {"ad", "application/json", ManagerSchemas.Ad},
      not_found: {"no such ad for this publisher", "application/json", ManagerSchemas.Error},
      conflict: {"stale write", "application/json", ManagerSchemas.Error},
      unprocessable_entity: {"validation failed", "application/json", ManagerSchemas.Error},
      service_unavailable:
        {"the change was rolled back", "application/json", ManagerSchemas.Error}
    ]

  def update(conn, %{"id" => id} = params) do
    params = Map.delete(params, "id")

    case Campaigns.update_ad(Manager.tenant!(conn), id, params, actor: Manager.actor!(conn)) do
      {:ok, ad} -> Manager.respond(conn, {:ok, Manager.render_entity(ad)})
      error -> Manager.respond(conn, error)
    end
  end

  operation :pause,
    summary: "pause an ad (active/inactive → inactive)",
    parameters: [id: [in: :path, type: :string, description: "ad id"]],
    responses: [
      ok: {"ad", "application/json", ManagerSchemas.Ad},
      not_found: {"no such ad for this publisher", "application/json", ManagerSchemas.Error},
      conflict:
        {"the status change is not allowed from the current status", "application/json",
         ManagerSchemas.Error},
      service_unavailable:
        {"the change was rolled back", "application/json", ManagerSchemas.Error}
    ]

  def pause(conn, %{"id" => id}), do: set_status(conn, id, :pause)

  operation :resume,
    summary: "resume an ad (inactive → active; archived is terminal)",
    parameters: [id: [in: :path, type: :string, description: "ad id"]],
    responses: [
      ok: {"ad", "application/json", ManagerSchemas.Ad},
      not_found: {"no such ad for this publisher", "application/json", ManagerSchemas.Error},
      conflict:
        {"the status change is not allowed from the current status", "application/json",
         ManagerSchemas.Error},
      service_unavailable:
        {"the change was rolled back", "application/json", ManagerSchemas.Error}
    ]

  def resume(conn, %{"id" => id}), do: set_status(conn, id, :resume)

  operation :archive,
    summary: "archive an ad; archived is terminal",
    parameters: [id: [in: :path, type: :string, description: "ad id"]],
    responses: [
      ok: {"ad", "application/json", ManagerSchemas.Ad},
      not_found: {"no such ad for this publisher", "application/json", ManagerSchemas.Error},
      conflict:
        {"the status change is not allowed from the current status", "application/json",
         ManagerSchemas.Error},
      service_unavailable:
        {"the change was rolled back", "application/json", ManagerSchemas.Error}
    ]

  def archive(conn, %{"id" => id}), do: set_status(conn, id, :archive)

  defp set_status(conn, id, verb) do
    case Campaigns.set_ad_status(Manager.tenant!(conn), id, verb, actor: Manager.actor!(conn)) do
      {:ok, ad} -> Manager.respond(conn, {:ok, Manager.render_entity(ad)})
      error -> Manager.respond(conn, error)
    end
  end

  operation :budget,
    summary: "The ad's budget position for a day",
    parameters: [
      id: [in: :path, type: :string, description: "ad id"],
      day: [
        in: :query,
        schema: %OpenApiSpex.Schema{type: :string, format: :date},
        description: "budget day (default today, UTC)"
      ]
    ],
    responses: [
      ok: {"budget position", "application/json", ManagerSchemas.AdBudget},
      not_found: {"no such ad for this publisher", "application/json", ManagerSchemas.Error}
    ]

  def budget(conn, %{"id" => id} = params) do
    with {:ok, day} <- parse_day(params["day"]),
         {:ok, position} <- Campaigns.ad_budget(Manager.tenant!(conn), id, day) do
      Manager.respond(conn, {:ok, Manager.render_budget(position)})
    else
      {:error, {:invalid_day, message}} -> Manager.respond(conn, {:error, {:validation, message}})
      error -> Manager.respond(conn, error)
    end
  end

  operation :set_budget,
    summary: "Set the ad's daily cap",
    parameters: [id: [in: :path, type: :string, description: "ad id"]],
    request_body: {"budget attributes", "application/json", ManagerSchemas.AdBudgetSet},
    responses: [
      ok: {"budget position", "application/json", ManagerSchemas.AdBudget},
      not_found: {"no such ad for this publisher", "application/json", ManagerSchemas.Error},
      unprocessable_entity: {"validation failed", "application/json", ManagerSchemas.Error}
    ]

  def set_budget(conn, %{"id" => id} = params) do
    params = Map.delete(params, "id")

    case Campaigns.set_ad_budget(Manager.tenant!(conn), id, params, actor: Manager.actor!(conn)) do
      {:ok, position} -> Manager.respond(conn, {:ok, Manager.render_budget(position)})
      error -> Manager.respond(conn, error)
    end
  end

  defp parse_day(nil), do: {:ok, nil}

  defp parse_day(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> {:ok, date}
      _ -> {:error, {:invalid_day, "day must be an ISO8601 date, got: #{inspect(value)}"}}
    end
  end
end
