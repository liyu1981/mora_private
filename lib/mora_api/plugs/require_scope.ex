defmodule MoraApi.Plugs.RequireScope do
  @moduledoc """
  Refuses a request whose token lacks the required scope.

  Runs after `MoraApi.Plugs.Auth`, which assigns `:mora_scopes` from the token's
  `scope` claim. The ads manager requires `manage`, so a leaked serving token —
  the kind that sits in a publisher's server config — cannot raise a budget cap or
  archive a campaign. `admin` implies every scope (see `MoraApi.Common.ApiToken`).

  A 403 rather than a 404: the route exists and the caller is authenticated, they
  are simply not allowed to use it. The refusal names the scope, so an operator
  minting a replacement token knows what to ask for.
  """

  import Plug.Conn

  alias MoraApi.Common.ApiToken

  def init(scope), do: scope

  def call(conn, required_scope) do
    scopes = Map.get(conn.assigns, :mora_scopes, [])

    if ApiToken.has_scope?(%{"scope" => scopes}, required_scope) do
      conn
    else
      body =
        Jason.encode!(%{
          error: "this token does not have the #{required_scope} scope",
          required_scope: required_scope
        })

      conn
      |> put_resp_content_type("application/json")
      |> send_resp(:forbidden, body)
      |> halt()
    end
  end
end
