defmodule MoraApi.Plugs.AuthTest do
  use MoraWeb.ConnCase

  test "401 when not provide token", %{conn: conn} do
    conn = get(conn, "/api/hello")
    assert response(conn, 401) == "Unauthorized"
  end
end
