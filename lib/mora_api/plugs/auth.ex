defmodule MoraApi.Plugs.Auth do
  import Plug.Conn
  def init(opts), do: opts

  def call(conn, _opts) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] ->
        # TODO: add more validation logic here, e.g., checking if token is valid
        assign(conn, :bearer_token, token)

      _ ->
        conn
        |> send_resp(401, "Unauthorized")
        |> halt()
    end
  end
end
