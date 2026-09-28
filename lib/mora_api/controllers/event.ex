defmodule MoraApi.Controllers.Event do
  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias Mora.ChRepo
  alias Mora.ChRepo.SignalCxr
  alias Mora.ChRepo.SignalCxrType
  alias MoraApi.Controllers.EventSchemas
  alias MoraApi.Common.ApiUtil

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
      Map.merge(body, query)
      |> Map.merge(%{"adp_id" => adp_id, "source_id" => source_id})
      |> put_ad_id_in_context()

    changeset = SignalCxr.changeset(%SignalCxr{}, params)

    if not changeset.valid? do
      raise ArgumentError, "Invalid input: #{inspect(changeset.errors)}"
    end

    case ChRepo.insert(changeset) do
      {:ok, record} ->
        # the ledger is authoritative for money, so the same event that lands in
        # ClickHouse also commits the budget held for this impression
        apply_side_effects(record, params)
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

  # The ad id is not a column on signal_cxr; it travels in the event context so the
  # budget reconciliation and the frequency cap can use it.
  defp put_ad_id_in_context(params) do
    case params["ad_ad_id"] do
      nil ->
        params

      ad_ad_id ->
        context = params["context"] || %{}

        params
        |> Map.put("context", Map.put(stringify(context), "ad_ad_id", ad_ad_id))
        |> Map.delete("ad_ad_id")
    end
  end

  defp stringify(context) when is_map(context) do
    Map.new(context, fn {k, v} -> {to_string(k), v} end)
  end

  defp stringify(_other), do: %{}

  # Impression events turn a budget reservation into spend, and feed the frequency
  # cap. Failures here are logged and swallowed: the advertiser's budget is already
  # held, and a budget accounting error must not fail the caller's tracking pixel.
  defp apply_side_effects(record, params) do
    case SignalCxrType.to_atom(record.type) do
      :impression -> commit_impression(record, params)
      _other -> :ok
    end
  rescue
    e ->
      Logger.error("Budget accounting failed for event: #{Exception.message(e)}")
      :ok
  end

  defp commit_impression(record, params) do
    user_id = params["user_id"] || record.user_id

    case Mora.Budget.commit(%{
           ad_ad_id: ad_ad_id_for(record),
           adp_id: record.adp_id,
           source_id: record.source_id,
           track_id: record.target_id,
           user_id: user_id,
           kind: :impression
         }) do
      {:ok, :committed} ->
        if is_binary(user_id) and is_binary(ad_ad_id_for(record)) do
          Mora.Budget.FrequencyCap.record_impression(
            record.adp_id,
            ad_ad_id_for(record),
            user_id
          )
        end

      {:error, reason} ->
        Logger.error("Failed to commit budget for track #{record.target_id}: #{inspect(reason)}")
    end
  end

  # The event carries the track id, which is how the reservation is found. The ad id
  # travels in the event context so the frequency cap and reconciliation have it.
  defp ad_ad_id_for(record) do
    case record.context do
      %{} = context -> context["ad_ad_id"] || context[:ad_ad_id]
      _ -> nil
    end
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
