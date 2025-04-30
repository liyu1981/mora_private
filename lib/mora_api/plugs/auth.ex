defmodule MoraApi.Plugs.Auth do
  import Plug.Conn

  alias MoraApi.Common.ApiToken

  def init(opts), do: opts

  def call(conn, _opts) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] ->
        # TODO: add more validation logic here, e.g., checking if token is valid
        case ApiToken.validate_token(token) do
          {:ok, %{"adp_id" => adp_id, "source_id" => source_id}} ->
            conn
            |> assign(:bearer_token, token)
            |> assign(:mora_adp_id, adp_id)
            |> assign(:mora_source_id, source_id)

          {:error, reason} ->
            conn
            |> send_resp(401, "Unauthorized: #{inspect(reason)}")
            |> halt()
        end

      _ ->
        conn
        |> send_resp(401, "Unauthorized")
        |> halt()
    end
  end
end
