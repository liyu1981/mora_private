defmodule MoraWeb.Manager.SessionController do
  @moduledoc """
  Login and logout for the ads-manager UI.

  A plain controller rather than a LiveView because LiveView cannot write the
  session outside mount: the login has to `put_session` after checking the
  password, which is a plug-level operation. Single operator password from
  config (`:manager_password`); a nil password — the production default unless
  `MORA_MANAGER_PASSWORD` is set — refuses login rather than defaulting to a
  known string.

  The publisher id is chosen at login and stored in the session, mirroring how
  the API's bearer token embeds its `adp_id`. Every LiveView then reads the
  tenant from the session, never from a parameter.
  """

  use MoraWeb, :controller

  require Logger

  def new(conn, _params) do
    render(conn, :new, default_adp_id: default_adp_id(), error: nil)
  end

  def create(conn, %{"adp_id" => adp_id, "password" => password}) do
    cond do
      not configured?() ->
        # no silent default: an unset production password must not be a way in
        Logger.error("ads manager login attempted but :manager_password is not configured")

        conn
        |> put_status(:service_unavailable)
        |> put_flash(:error, "The manager password is not configured; set MORA_MANAGER_PASSWORD.")
        |> render(:new, default_adp_id: adp_id, error: "not configured")

      adp_id == "" ->
        render(conn, :new, default_adp_id: adp_id, error: "publisher id is required")

      valid_password?(password) ->
        conn
        # a fresh session on login: a pre-login session cannot be replayed
        # against the authenticated one
        |> configure_session(renew: true)
        |> put_session(:manager, %{"adp_id" => adp_id})
        |> redirect(to: "/manager")

      true ->
        render(conn, :new, default_adp_id: adp_id, error: "invalid password")
    end
  end

  def create(conn, _params) do
    render(conn, :new, default_adp_id: default_adp_id(), error: "password is required")
  end

  def delete(conn, _params) do
    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> redirect(to: "/manager/login")
  end

  defp configured?, do: is_binary(password())

  defp password, do: Application.get_env(:mora, :manager_password)

  defp valid_password?(attempt) when is_binary(attempt) do
    Plug.Crypto.secure_compare(attempt, password())
  end

  defp valid_password?(_attempt), do: false

  defp default_adp_id, do: Application.get_env(:mora, :manager_default_adp_id, "adp_dev")
end
