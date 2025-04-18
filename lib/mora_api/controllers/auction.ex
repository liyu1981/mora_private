defmodule MoraApi.Controllers.Auction do
  @moduledoc """
  This is the endpoint for asking the system to return ads for list of ad slots (a.k.a, auction).
  """

  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias MoraApi.Schemas

  tags(["auction"])

  operation :index,
    summary: "Ask the system to return ads for list of ad slots",
    request_body: {
      "The params for which/how/what to return",
      "application/json",
      Schemas.AuctionParams
    },
    responses: [
      ok: {
        "Successful response will be a list of ad with bidding info and tracking data",
        "application/json",
        %OpenApiSpex.Schema{}
      }
    ]

  def index(conn, _params) do
    # TODO: fill this place with real impl
    conn
    |> put_status(:ok)
    |> json([])
  end
end
