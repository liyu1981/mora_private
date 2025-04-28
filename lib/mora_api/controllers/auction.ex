defmodule MoraApi.Controllers.Auction do
  @moduledoc """
  This is the endpoint for asking the system to return ads for list of ad slots (a.k.a, auction).
  """

  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias MoraApi.Common.ApiUtil
  alias MoraApi.Controllers.AuctionSchemas

  tags(["auction"])

  operation :index,
    summary: "Ask the system to return ads for list of ad slots",
    request_body: {
      "auction body, must provide",
      "application/json",
      AuctionSchemas.AuctionBody
    },
    responses: [
      ok: {
        "Successful response will be a list of ad with bidding info and tracking data",
        "application/json",
        %OpenApiSpex.Schema{}
      }
    ]

  def index(%Plug.Conn{body_params: body_params} = conn, _params) do
    # TODO: fill this place with real impl
    [adp_id] = ApiUtil.try_get_auth_params(conn, [:mora_adp_id])

    results =
      Mora.Recall.recall_ads(adp_id, body_params)
      |> Mora.Bidding.place_bids()
      |> Mora.Auction.do_auction()

    conn
    |> put_status(:ok)
    |> json(results)
  rescue
    e in KeyError ->
      conn |> put_status(:bad_request) |> json(%{error: "Auth error #{e.message}"})
  end
end
