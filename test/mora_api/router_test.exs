defmodule MoraApi.RouterTest do
  use MoraWeb.ConnCase, async: true

  use Mora.APITestHelper

  test "GET /spec/openapi", %{conn: conn} do
    conn = get(conn, "/api/spec/openapi")
    assert json_response(conn, 200)["info"]["title"] == "Project Mora API"
  end

  test "GET /api/hello", %{conn: conn} do
    conn = get(conn, "/api/hello")
    assert json_response(conn, 200)["message"] == "Hello from API"
  end

  test "/api/not_valid", %{conn: conn} do
    conn = get(conn, "/api/not_valid")
    assert json_response(conn, 404)["error"] == "Not found"

    conn = post(conn, "/api/not_valid")
    assert json_response(conn, 404)["error"] == "Not found"

    conn = put(conn, "/api/not_valid")
    assert json_response(conn, 404)["error"] == "Not found"

    conn = delete(conn, "/api/not_valid")
    assert json_response(conn, 404)["error"] == "Not found"

    conn = patch(conn, "/api/not_valid")
    assert json_response(conn, 404)["error"] == "Not found"
  end
end
