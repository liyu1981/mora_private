defmodule MoraApi.Controllers.Event do
  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias Mora.ChRepo
  alias Mora.ChRepo.SignalCxr
  alias Mora.ChRepo.SignalCxrType
  alias MoraApi.Controllers.EventSchemas

  require Logger

  tags(["event"])

  operation :index,
    summary: "Event API, a.k.a., pixel",
    parameters: [
      target_id: [
        in: :query,
        type: :string,
        description: "target pixel/ad/slot/tracking id",
        example: "CgImZdncxoVV_oyt8HjDq"
      ],
      type: [
        in: :query,
        type: :integer,
        description: "event type, #{SignalCxrType.possible_values()}",
        example: 0
      ],
      timestamp: [in: :query, type: :string],
      user_id: [in: :query, type: :string],
      session_id: [in: :query, type: :string],
      context: [in: :query, type: :object]
    ],
    request_body: {
      "Optional event body. Values provided here will merged with query parameters.",
      "application/json",
      EventSchemas.EventBody
    },
    responses: [
      ok: {
        "1x1 transparent PNG pixel",
        "image/png",
        %OpenApiSpex.Schema{
          type: :string,
          format: :binary
        }
      }
    ]

  def index(%Plug.Conn{body_params: body, query_params: query} = conn, _params) do
    [adp_id, source_id] = try_get_params(conn, [:mora_adp_id, :mora_source_id])

    params =
      Map.merge(body, query)
      |> Map.merge(%{"adp_id" => adp_id, "source_id" => source_id})

    changeset = SignalCxr.changeset(%SignalCxr{}, params)

    if not changeset.valid? do
      raise ArgumentError, "Invalid input: #{inspect(changeset.errors)}"
    end

    case ChRepo.insert(changeset) do
      {:ok, _record} ->
        resp_pixel_png(conn)

      {:error, reason} ->
        Logger.error("Database insert error: #{inspect(reason)}")

        conn
        |> put_status(:internal_server_error)
        |> json(%{error: "Internal server error"})
    end
  rescue
    e in KeyError ->
      conn |> put_status(:bad_request) |> json(%{error: "Auth error #{e.message}"})

    e in ArgumentError ->
      conn
      |> put_status(:bad_request)
      |> json(%{error: e.message})

    _e ->
      conn
      |> put_status(:bad_request)
      |> json(%{error: "unknown error"})
  end

  defp resp_pixel_png(conn) do
    pixel_png =
      <<137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0, 1, 8,
        6, 0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 1, 115, 82, 71, 66, 0, 174, 206, 28, 233, 0, 0, 0,
        10, 73, 68, 65, 84, 8, 153, 99, 0, 1, 0, 0, 5, 0, 1, 13, 10, 46, 122, 0, 0, 0, 0, 73, 69,
        78, 68, 174, 66, 96, 130>>

    conn
    |> put_resp_content_type("image/png")
    |> send_resp(200, pixel_png)
  end

  defp try_get_params(%{assigns: assigns} = _conn, keys) do
    Enum.map(keys, fn key -> Map.fetch!(assigns, key) end)
  end
end
