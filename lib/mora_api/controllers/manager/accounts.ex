defmodule MoraApi.Controllers.Manager.Accounts do
  @moduledoc """
  Ad accounts: the container a campaign belongs to.

  An account is tenancy plumbing with a currency attached; it has no delivery of
  its own, so unlike campaigns and ads it has no pause/resume verbs — deactivation
  is a status change, not a flight decision.
  """

  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias Mora.Campaigns
  alias MoraApi.Controllers.Manager
  alias MoraApi.Controllers.ManagerSchemas

  tags(["manager", "accounts"])

  operation :index,
    summary: "List the publisher's ad accounts",
    responses: [
      ok: {"accounts", "application/json", ManagerSchemas.AccountList}
    ]

  def index(conn, _params) do
    accounts =
      conn
      |> Manager.tenant!()
      |> Campaigns.list_accounts()
      |> Enum.map(&Manager.render_entity/1)

    Manager.respond(conn, {:ok, accounts})
  end

  operation :show,
    summary: "Fetch one ad account",
    parameters: [id: [in: :path, type: :string, description: "account id"]],
    responses: [
      ok: {"account", "application/json", ManagerSchemas.Account},
      not_found: {"no such account for this publisher", "application/json", ManagerSchemas.Error}
    ]

  def show(conn, %{"id" => id}) do
    tenant = Manager.tenant!(conn)

    case Campaigns.get_account(tenant, id) do
      nil -> Manager.respond(conn, {:error, :not_found})
      account -> Manager.respond(conn, {:ok, Manager.render_entity(account)})
    end
  end

  operation :create,
    summary: "Create an ad account",
    request_body: {"account attributes", "application/json", ManagerSchemas.AccountCreate},
    responses: [
      created: {"account", "application/json", ManagerSchemas.Account},
      unprocessable_entity: {"validation failed", "application/json", ManagerSchemas.Error}
    ]

  def create(conn, %{} = params) do
    Manager.idempotent_create(conn, "account", fn ->
      case Campaigns.create_account(Manager.tenant!(conn), params, actor: Manager.actor!(conn)) do
        {:ok, account} -> {:ok, Manager.render_entity(account), :created}
        error -> error
      end
    end)
  end

  operation :update,
    summary: "Update an ad account",
    parameters: [id: [in: :path, type: :string, description: "account id"]],
    request_body: {"account attributes", "application/json", ManagerSchemas.AccountUpdate},
    responses: [
      ok: {"account", "application/json", ManagerSchemas.Account},
      not_found: {"no such account for this publisher", "application/json", ManagerSchemas.Error},
      conflict: {"stale write", "application/json", ManagerSchemas.Error},
      unprocessable_entity: {"validation failed", "application/json", ManagerSchemas.Error}
    ]

  def update(conn, %{"id" => id} = params) do
    params = Map.delete(params, "id")

    case Campaigns.update_account(Manager.tenant!(conn), id, params, actor: Manager.actor!(conn)) do
      {:ok, account} -> Manager.respond(conn, {:ok, Manager.render_entity(account)})
      error -> Manager.respond(conn, error)
    end
  end
end
