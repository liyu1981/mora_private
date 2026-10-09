defmodule MoraWeb.Manager.CreativesLive do
  @moduledoc """
  The creative list, with pause/resume/archive verbs.

  A creative's `creative_spec` is edited through the API (its shape is the
  render contract, free-form by design); the UI covers the operation an
  operator reaches for constantly — swapping which creatives are live.
  """

  use MoraWeb, :live_view

  import MoraWeb.Manager.Helpers

  embed_templates "creatives_live/*"

  alias Mora.Campaigns

  @impl true
  def mount(_params, _session, socket) do
    {:ok, load(socket)}
  end

  @impl true
  def render(assigns), do: index(assigns)

  @impl true
  def handle_event("set_status", %{"id" => id, "verb" => verb}, socket) do
    verb = String.to_existing_atom(verb)

    case set_creative_status(socket.assigns.adp_id, id, verb) do
      {:ok, creative} ->
        {:noreply,
         socket
         |> put_flash(:info, "#{creative.name} #{verb}d")
         |> reload()}

      {:error, _reason} ->
        {:noreply,
         socket
         |> put_flash(:error, "The change could not be applied")
         |> reload()}
    end
  end

  # Creatives have no delivery to pause, so their status is a plain update —
  # the one entity whose status an update may set, by design of Mora.Campaigns.
  defp set_creative_status(adp_id, id, verb) do
    status =
      case verb do
        :pause -> "inactive"
        :resume -> "active"
        :archive -> "archived"
      end

    Campaigns.update_creative(adp_id, id, %{status: status}, actor: "manager-ui")
  end

  defp load(socket) do
    assign(socket,
      page_title: "Creatives",
      creatives: Campaigns.list_creatives(socket.assigns.adp_id)
    )
  end

  defp reload(socket), do: load(socket)
end
