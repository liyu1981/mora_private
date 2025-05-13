defmodule MoraApi.Controllers.AdServe do
  @moduledoc """
  This is the endpoint for asking the system to return ads for list of ad slots (a.k.a, auction).
  """

  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias MoraApi.Common.ApiUtil
  alias MoraApi.Controllers.AdServeSchemas

  require Logger

  plug OpenApiSpex.Plug.CastAndValidate, render_error: MoraApi.RenderError

  tags(["auction"])

  operation :index,
    summary: "Ask the system to return ads for list of ad slots",
    request_body: {
      "auction body, must provide",
      "application/json",
      AdServeSchemas.AdServeBody
    },
    responses: [
      ok: {
        "Successful response will be a list of ad with bidding info and tracking data",
        "application/json",
        %OpenApiSpex.Schema{}
      }
    ]

  def index(
        %Plug.Conn{body_params: body_params} =
          conn,
        _params
      ) do
    # TODO: fill this place with real impl

    [adp_id] = ApiUtil.try_get_auth_params(conn, [:mora_adp_id])

    init_pipeline =
      Map.from_struct(body_params)
      |> Map.put(:id, Nanoid.generate())
      |> Map.put(:adp_id, adp_id)
      |> Map.put_new(:auction_type, "gsp")

    pipeline =
      init_pipeline
      |> Mora.Recall.recall_ads()
      |> Mora.Bidding.place_bids()
      |> Mora.Auction.do_auction()

    conn
    |> put_status(:ok)
    |> json(pipeline)
  rescue
    e in KeyError ->
      Logger.error("Key Error: #{Exception.format(:error, e, __STACKTRACE__)}")

      conn |> put_status(:bad_request) |> json(%{error: "Auth error #{e.message}"})

    e ->
      Logger.error("Ad serve error: #{Exception.format(:error, e, __STACKTRACE__)}")
      IO.puts("Ad serve error: #{Exception.format(:error, e, __STACKTRACE__)}")

      conn
      |> put_status(:internal_server_error)
      |> json(%{error: "Internal server error"})
  end
end
