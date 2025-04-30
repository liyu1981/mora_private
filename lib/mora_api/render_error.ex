defmodule MoraApi.RenderError do
  alias Plug.Conn

  def init(opts), do: opts

  def call(conn, reason) do
    msg =
      case reason do
        [%OpenApiSpex.Cast.Error{reason: reason, value: value, path: path}] ->
          %{error: %{reason: reason, value: value, path: path}}

        _ ->
          %{error: inspect(reason)}
      end
      |> Jason.encode!()

    conn
    |> Conn.put_resp_content_type("application/json")
    |> Conn.send_resp(400, msg)
  end
end
