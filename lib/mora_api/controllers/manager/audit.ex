defmodule MoraApi.Controllers.Manager.Audit do
  @moduledoc """
  The audit trail: recent manager activity for the authenticated publisher.

  Answering "who changed this, and when" is the whole point of the table, so the
  endpoint is read-only, tenant-scoped like every other manager route, and capped
  — an audit trail is a question you ask, not a feed you stream.
  """

  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias Mora.Audit
  alias MoraApi.Controllers.Manager
  alias MoraApi.Controllers.ManagerSchemas

  tags(["manager", "audit"])

  operation :index,
    summary: "Recent manager activity for this publisher",
    parameters: [
      entity_type: [
        in: :query,
        schema: %OpenApiSpex.Schema{type: :string, enum: ~w(account campaign creative ad)},
        description: "narrow to one entity type"
      ],
      entity_id: [
        in: :query,
        schema: %OpenApiSpex.Schema{type: :string},
        description: "narrow to one entity"
      ],
      limit: [
        in: :query,
        schema: %OpenApiSpex.Schema{type: :integer},
        description: "max rows (default 100, cap 500)"
      ]
    ],
    responses: [
      ok: {"audit entries, newest first", "application/json", ManagerSchemas.AuditList}
    ]

  def index(conn, params) do
    filters = %{
      entity_type: params["entity_type"],
      entity_id: params["entity_id"],
      limit: params["limit"]
    }

    # a filter with only one half of the pair cannot narrow anything, and would
    # silently widen the query to the whole trail
    filters =
      if is_binary(filters.entity_type) and is_binary(filters.entity_id) do
        filters
      else
        %{limit: filters.limit}
      end

    entries =
      conn
      |> Manager.tenant!()
      |> Audit.list(filters)
      |> Enum.map(&render_entry/1)

    Manager.respond(conn, {:ok, entries})
  end

  defp render_entry(entry) do
    %{
      "id" => entry.id,
      "actor" => entry.actor,
      "action" => entry.action,
      "entity_type" => entry.entity_type,
      "entity_id" => entry.entity_id,
      "changes" => entry.changes,
      "inserted_at" => NaiveDateTime.to_iso8601(entry.inserted_at)
    }
  end
end
