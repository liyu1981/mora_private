defmodule MoraWeb.Manager.CampaignsLive do
  @moduledoc """
  The campaign list: status, flight info, and the pause/resume/archive verbs
  inline, so an operator can stop delivery without leaving the page.

  The verbs call the same `Mora.Campaigns.set_campaign_status/3` the API uses,
  which re-projects the campaign's ads in the same transaction — a pause here is
  effective on the next ad request, not eventually.
  """

  use MoraWeb, :live_view

  import MoraWeb.Manager.Helpers

  embed_templates "campaigns_live/*"

  alias Mora.Campaigns

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Campaigns")}
  end

  @impl true
  def render(assigns), do: index(assigns)

  @impl true
  def handle_params(%{"status" => status} = params, _url, socket) do
    {:noreply, load(socket, params, status)}
  end

  def handle_params(params, _url, socket) do
    {:noreply, load(socket, params, nil)}
  end

  @impl true
  def handle_event("set_status", %{"id" => id, "verb" => verb}, socket) do
    verb = String.to_existing_atom(verb)

    case Campaigns.set_campaign_status(socket.assigns.adp_id, id, verb, actor: "manager-ui") do
      {:ok, campaign} ->
        {:noreply,
         socket
         |> put_flash(:info, "#{campaign.name} #{verb}d")
         |> reload()}

      {:error, :invalid_transition} ->
        {:noreply,
         socket
         |> put_flash(:error, "That status change is not allowed from the current status")
         |> reload()}

      {:error, _reason} ->
        {:noreply,
         socket
         |> put_flash(:error, "The change could not be applied")
         |> reload()}
    end
  end

  defp load(socket, params, status) do
    filters = %{}

    filters =
      if status in ["active", "inactive", "archived"],
        do: Map.put(filters, :status, status),
        else: filters

    campaigns = Campaigns.list_campaigns(socket.assigns.adp_id, filters)

    socket
    |> assign(
      campaigns: campaigns,
      status: status,
      # live_patch links carry the current query string
      live_action_params: params
    )
  end

  defp reload(socket) do
    load(socket, socket.assigns.live_action_params, socket.assigns.status)
  end
end
