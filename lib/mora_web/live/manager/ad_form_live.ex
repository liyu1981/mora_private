defmodule MoraWeb.Manager.AdFormLive do
  @moduledoc """
  Create and edit an ad: its creative, cost model, bid, landing URL and flight
  window.

  An ad is the join of a campaign (from the URL), a creative and a bid, so this
  form is where the money decisions are made — and the fields map onto the shapes
  `Mora.Campaigns` validates at write time: a fixed `bid` or a paced `amount` with
  a window, a cost model the projector can price, a landing URL, and a schedule
  that runs forwards. A bid that would project into no bid is refused here, at the
  keyboard, rather than as an ad that silently never serves.

  Schedule times are entered as `datetime-local` (no timezone) and stored as
  UTC — the browser's local time is treated as UTC, which is honest for a flight
  window and documented in the form.
  """

  use MoraWeb, :live_view

  embed_templates "ad_form_live/*"

  alias Mora.Campaigns

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket}
  end

  # the template is chosen by live_action; the :show template in the campaign
  # LiveView is named "detail" because `show/1` is taken by CoreComponents' modal
  @impl true
  def render(assigns) do
    case assigns.live_action do
      :new -> new(assigns)
      :edit -> edit(assigns)
    end
  end

  @impl true
  def handle_params(%{"id" => id}, _url, socket) do
    adp_id = socket.assigns.adp_id

    case Campaigns.get_ad(adp_id, id) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "No such ad")
         |> push_navigate(to: "/manager/campaigns")}

      ad ->
        {:noreply,
         socket
         |> assign(
           page_title: "Edit ad",
           ad: ad,
           form: form_values(ad),
           errors: %{},
           creatives: Campaigns.list_creatives(adp_id)
         )}
    end
  end

  def handle_params(%{"campaign_id" => campaign_id}, _url, socket) do
    adp_id = socket.assigns.adp_id

    case Campaigns.get_campaign(adp_id, campaign_id) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "No such campaign")
         |> push_navigate(to: "/manager/campaigns")}

      campaign ->
        {:noreply,
         socket
         |> assign(
           page_title: "New ad",
           live_action: :new,
           campaign: campaign,
           ad: nil,
           form: new_form_values(),
           errors: %{},
           creatives: Campaigns.list_creatives(adp_id)
         )}
    end
  end

  @impl true
  def handle_event("save", %{"ad" => params}, socket) do
    adp_id = socket.assigns.adp_id
    attrs = attrs_from(params)

    result =
      case socket.assigns.live_action do
        :new ->
          Campaigns.create_ad(
            adp_id,
            Map.put(attrs, "campaign_id", socket.assigns.campaign.ad_campaign_id),
            actor: "manager-ui"
          )

        :edit ->
          Campaigns.update_ad(adp_id, socket.assigns.ad.ad_ad_id, attrs, actor: "manager-ui")
      end

    case result do
      {:ok, ad} ->
        {:noreply,
         socket
         |> put_flash(:info, "Saved ad #{ad.ad_ad_id}")
         |> push_navigate(to: "/manager/campaigns/#{campaign_id_of(ad, socket)}")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(
           form: Map.merge(socket.assigns.form, params),
           errors: translate_errors(changeset)
         )}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(form: Map.merge(socket.assigns.form, params))
         |> put_flash(:error, error_message(reason))}
    end
  end

  defp campaign_id_of(ad, socket) do
    case socket.assigns do
      %{campaign: %{ad_campaign_id: id}} -> id
      _ -> ad.cid
    end
  end

  defp new_form_values do
    %{
      "creative_id" => "",
      "cost_model" => "cpm",
      "bid" => "",
      "amount" => "",
      "start_at" => "",
      "end_at" => "",
      "url" => "",
      "from" => "",
      "to" => ""
    }
  end

  defp form_values(ad) do
    budget = ad.budget || %{}
    schedule = ad.schedule || %{}
    landing = ad.landing_spec || %{}

    %{
      "creative_id" => ad.creative_id || "",
      "cost_model" => to_string(ad.cost_model),
      "bid" => number_value(budget["bid"]),
      "amount" => number_value(budget["amount"]),
      "start_at" => budget["start_at"] || "",
      "end_at" => budget["end_at"] || "",
      "url" => landing["url"] || "",
      "from" => naive_value(schedule["from"]),
      "to" => naive_value(schedule["to"])
    }
  end

  defp number_value(nil), do: ""
  defp number_value(value) when is_number(value), do: to_string(value)
  defp number_value(value), do: to_string(value)

  # datetime-local inputs carry "YYYY-MM-DDTHH:MM"; the schedule stores full
  # ISO8601. Missing seconds and a zone are added here rather than in the
  # changeset, so the stored value matches what the operator saw.
  defp naive_value(nil), do: ""
  defp naive_value(""), do: ""

  defp naive_value(iso) when is_binary(iso) do
    iso
    |> String.slice(0, 16)
  end

  # The form speaks the API's vocabulary: a fixed bid or a paced amount, a landing
  # URL, and a schedule. Which shape the budget takes is decided by which field the
  # operator filled — a bid and a paced amount are mutually exclusive, and an empty
  # one is left out so the context's validation names the missing piece.
  defp attrs_from(params) do
    %{
      "creative_id" => blank_to_nil(params["creative_id"]),
      "cost_model" => params["cost_model"],
      "budget" => budget_from(params),
      "landing_spec" => %{"url" => params["url"]},
      "schedule" => %{"from" => iso_or_nil(params["from"]), "to" => iso_or_nil(params["to"])}
    }
  end

  defp budget_from(params) do
    fixed = %{"bid" => parse_number(params["bid"])}

    paced = %{
      "amount" => parse_number(params["amount"]),
      "start_at" => iso_or_nil(params["start_at"]),
      "end_at" => iso_or_nil(params["end_at"])
    }

    cond do
      # a paced amount with a window is a paced bid; the fixed bid is ignored
      paced["amount"] && paced["start_at"] && paced["end_at"] -> paced
      # a bare number is a fixed bid
      fixed["bid"] -> fixed
      # nothing filled in: hand the context an empty map so its validation says
      # what is missing, rather than guessing a shape
      true -> %{}
    end
  end

  defp parse_number(value) when is_binary(value) do
    case Float.parse(value) do
      {number, _rest} -> number
      :error -> nil
    end
  end

  defp parse_number(value) when is_number(value), do: value
  defp parse_number(_value), do: nil

  defp iso_or_nil(nil), do: nil
  defp iso_or_nil(""), do: nil

  defp iso_or_nil(value) when is_binary(value) do
    # datetime-local gives no seconds or zone; assume UTC, the system's convention
    if String.length(value) == 16, do: value <> ":00Z", else: value
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp translate_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
    |> Map.new(fn {field, messages} -> {to_string(field), Enum.join(messages, ", ")} end)
  end

  defp error_message(:not_found), do: "No such ad"
  defp error_message(:stale), do: "Modified by another request; reload and retry"
  defp error_message({:validation, message}) when is_binary(message), do: message
  defp error_message({:unknown_creative, id}), do: "No such creative: #{id}"
  defp error_message(_reason), do: "The change could not be applied"
end
