defmodule MoraWeb.Manager.AuthHook do
  @moduledoc """
  Gates every ads-manager LiveView on a logged-in session.

  The UI's tenant comes from the session exactly as the API's comes from the
  bearer token: chosen at login, then fixed for the lifetime of the session and
  passed to every `Mora.Campaigns` / `Mora.Manager.Report` call. The LiveViews
  never read a tenant from the URL or a form — the same rule the controllers
  follow, so the context's tenant scoping is the only place isolation lives.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [redirect: 2]

  @login_path "/manager/login"

  def on_mount(:ensure_authenticated, _params, session, socket) do
    case get_in(session, ["manager", "adp_id"]) do
      adp_id when is_binary(adp_id) and adp_id != "" ->
        {:cont, assign(socket, :adp_id, adp_id)}

      _ ->
        {:halt, redirect(socket, to: @login_path)}
    end
  end
end
