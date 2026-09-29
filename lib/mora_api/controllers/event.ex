defmodule MoraApi.Controllers.Event do
  @moduledoc """
  The tracking pixel.

  Validates and signs the event, hands it to Kafka, and returns a 1x1 transparent PNG.
  Nothing analytical happens on this path: the analytics copy and the budget ledger
  are both written downstream by `Mora.Signal.Consumer`, so a slow or unavailable
  ClickHouse cannot make an advertiser's page wait.

  Authentication is either a Bearer token or the HMAC signature that
  `Mora.Render` puts in every tracking URL, because a pixel is fired from an
  `<img src>` and cannot send a header.
  """

  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias Mora.ChRepo.SignalCxrType
  alias Mora.Signal.Event
  alias Mora.Signal.Producer
  alias MoraApi.Common.ApiUtil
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
    [adp_id, source_id] = ApiUtil.try_get_auth_params(conn, [:mora_adp_id, :mora_source_id])

    params =
      body
      |> normalize_context(query)
      |> Map.merge(%{
        "adp_id" => adp_id,
        "source_id" => source_id,
        "timestamp" => Map.get(query, "timestamp") || DateTime.utc_now() |> DateTime.to_iso8601()
      })

    case build_event(params) do
      {:ok, event} ->
        # publish, then return the pixel: the caller is an <img src> and must not wait
        # on an analytics store
        :ok = Producer.publish(event)

        # piped, not discarded: Plug.Conn is immutable, so a discarded
        # put_cors_headers/1 result would silently drop every CORS header
        conn
        |> put_cors_headers()
        |> resp_pixel_png()

      {:error, reason} ->
        Logger.warning("Rejecting tracking event: #{inspect(reason)}")

        conn
        |> put_status(:bad_request)
        |> json(%{error: to_string(reason)})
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

  # The ad id is not a query parameter of its own; it travels inside the event
  # context so the ledger and the frequency cap can attribute the event.
  defp normalize_context(body, query) do
    body
    |> Map.merge(query)
    |> put_ad_id_in_context()
  end

  defp put_ad_id_in_context(params) do
    case params["ad_ad_id"] do
      nil ->
        params

      ad_ad_id ->
        params
        |> Map.put("context", Map.put(stringify(params["context"]), "ad_ad_id", ad_ad_id))
        |> Map.delete("ad_ad_id")
    end
  end

  defp stringify(context) when is_map(context) do
    Map.new(context, fn {k, v} -> {to_string(k), v} end)
  end

  defp stringify(_context), do: %{}

  # Validates the event before it is queued, so a malformed one is rejected at the
  # edge rather than becoming a poison message the consumer has to skip. The shape it
  # builds is Mora.Signal.Event, the contract the consumer reads.
  defp build_event(params) do
    with {:ok, type} <- parse_type(params["type"]),
         {:ok, timestamp} <- parse_timestamp(params["timestamp"]) do
      event =
        Event.build(%{
          type: type,
          target_id: params["target_id"],
          timestamp: timestamp,
          adp_id: params["adp_id"],
          source_id: params["source_id"],
          user_id: params["user_id"],
          session_id: params["session_id"],
          ad_ad_id: ad_ad_id_from(params),
          ad_campaign_id: ad_campaign_id_from(params),
          slot_id: context_get(params, "slot_id"),
          request_id: context_get(params, "request_id")
        })

      if Event.valid?(event), do: {:ok, event}, else: {:error, "invalid tracking event"}
    else
      _ -> {:error, "invalid tracking event"}
    end
  end

  defp parse_type(nil), do: {:error, "missing type"}
  defp parse_type(value) when is_integer(value), do: {:ok, value}

  defp parse_type(value) when is_binary(value) do
    case Integer.parse(value) do
      {type, ""} -> {:ok, type}
      _ -> {:error, "invalid type"}
    end
  end

  defp parse_type(_value), do: {:error, "invalid type"}

  defp parse_timestamp(nil), do: {:ok, DateTime.utc_now() |> DateTime.to_iso8601()}

  defp parse_timestamp(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _offset} -> {:ok, DateTime.to_iso8601(dt)}
      _ -> {:error, "invalid timestamp"}
    end
  end

  defp parse_timestamp(_value), do: {:error, "invalid timestamp"}

  defp ad_ad_id_from(params), do: context_get(params, "ad_ad_id")
  defp ad_campaign_id_from(params), do: context_get(params, "ad_campaign_id")

  defp context_get(params, key) do
    case params["context"] do
      %{} = context -> Map.get(context, key)
      _ -> nil
    end
  end

  # A browser SDK fires this cross-origin, so the response has to say so.
  defp put_cors_headers(conn) do
    origin = List.first(get_req_header(conn, "origin"))

    conn
    |> put_resp_header("access-control-allow-origin", origin || "*")
    |> put_resp_header("access-control-allow-methods", "GET, POST, OPTIONS")
    |> put_resp_header("access-control-allow-headers", "authorization, content-type")
    |> put_resp_header("vary", "Origin")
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
end
