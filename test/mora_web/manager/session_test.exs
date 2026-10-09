defmodule MoraWeb.Manager.SessionTest do
  @moduledoc """
  Ads-manager login and logout.

  The password comes from config and is compared in constant time; an unset
  password must refuse login rather than default to a known string, because the
  production default is unset. The tenant is chosen at login and lives in the
  session — these tests pin that too, since every LiveView reads it from there.
  """

  use MoraWeb.ConnCase, async: false

  # not async: the "not configured" test mutates :manager_password globally, and
  # must restore the config/test.exs value rather than delete it — delete_env
  # would remove the value for every later test in the run
  setup do
    original = Application.get_env(:mora, :manager_password)
    on_exit(fn -> Application.put_env(:mora, :manager_password, original) end)
    :ok
  end

  @password "test-password"

  test "GET /manager/login renders the form", %{conn: conn} do
    conn = get(conn, "/manager/login")
    assert html_response(conn, 200) =~ "Mora ads manager"
    assert html_response(conn, 200) =~ "Publisher id"
  end

  test "a wrong password is refused and stays on the form", %{conn: conn} do
    conn = post(conn, "/manager/login", %{adp_id: "adp_dev", password: "wrong"})
    assert html_response(conn, 200) =~ "invalid password"
  end

  test "a missing publisher id is refused", %{conn: conn} do
    conn = post(conn, "/manager/login", %{adp_id: "", password: @password})
    assert html_response(conn, 200) =~ "publisher id is required"
  end

  test "the right password logs in and lands on the dashboard", %{conn: conn} do
    conn = post(conn, "/manager/login", %{adp_id: "adp_dev", password: @password})
    assert redirected_to(conn) == "/manager"

    # the session carries the tenant; following the redirect keeps it
    conn = get(recycle(conn), "/manager")
    assert html_response(conn, 200) =~ "Dashboard"
    assert html_response(conn, 200) =~ "adp_dev"
  end

  test "protected pages redirect to login when logged out", %{conn: conn} do
    conn = get(conn, "/manager")
    assert redirected_to(conn) == "/manager/login"

    conn = get(recycle(conn), "/manager/campaigns")
    assert redirected_to(conn) == "/manager/login"
  end

  test "logout clears the session and refuses the manager afterwards", %{conn: conn} do
    conn = post(conn, "/manager/login", %{adp_id: "adp_dev", password: @password})
    conn = delete(recycle(conn), "/manager/logout")
    assert redirected_to(conn) == "/manager/login"

    conn = get(recycle(conn), "/manager")
    assert redirected_to(conn) == "/manager/login"
  end

  test "login is refused when no password is configured", %{conn: conn} do
    Application.put_env(:mora, :manager_password, nil)

    conn = post(conn, "/manager/login", %{adp_id: "adp_dev", password: "anything"})
    assert response(conn, 503)
    assert html_response(conn, 503) =~ "not configured"
  end
end
