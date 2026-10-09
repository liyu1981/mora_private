defmodule MoraWeb.Manager.CampaignLive do
  @moduledoc """
  One campaign: its form (new/edit), its ads with pause/resume/archive, and each
  ad's daily budget.

  The map columns are edited as JSON textareas rather than a bespoke form: the
  shapes are free-form maps whose contract is enforced by `Mora.Campaigns` at
  write time, and the write-time error is rendered under the offending field. A
  pretty form builder for `audience_target` is the plan's M4 stretch, not this
  slice.

  Forms carry the values in socket assigns rather than a changeset, because the
  context's changesets validate map contents the form layer cannot represent;
  on a validation error the raw input is preserved and the errors are mapped
  back onto the fields.
  """

  use MoraWeb, :live_view

  import MoraWeb.Manager.Helpers

  embed_templates "campaign_live/*"

  alias Mora.Campaigns
  alias Mora.Recall.AdsProjector

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket}
  end

  # the template is chosen by live_action: :new/:edit get the form, :show the
  # campaign page with its ads and budgets. The :show template is named
  # "detail" because `show/1` is taken by CoreComponents' modal.
  @impl true
  def render(assigns) do
    case assigns.live_action do
      :show -> detail(assigns)
      :new -> new(assigns)
      :edit -> edit(assigns)
    end
  end

  @impl true
  def handle_params(%{"id" => id}, _url, socket) do
    adp_id = socket.assigns.adp_id

    case Campaigns.get_campaign(adp_id, id) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "No such campaign")
         |> push_navigate(to: "/manager/campaigns")}

      campaign ->
        {:noreply,
         socket
         |> assign(
           page_title: campaign.name,
           live_action: socket.assigns.live_action,
           campaign: campaign,
           form: form_values(campaign),
           errors: %{},
           ads: Campaigns.list_ads(adp_id, %{campaign_id: id}),
           ad_budgets: ad_budgets(adp_id, id),
           accounts: Campaigns.list_accounts(adp_id),
           creatives: Campaigns.list_creatives(adp_id)
         )}
    end
  end

  def handle_params(_params, _url, socket) do
    {:noreply,
     socket
     |> assign(
       page_title: "New campaign",
       live_action: :new,
       campaign: nil,
       form: new_form_values(),
       errors: %{},
       ads: [],
       ad_budgets: %{},
       accounts: Campaigns.list_accounts(socket.assigns.adp_id),
       creatives: Campaigns.list_creatives(socket.assigns.adp_id)
     )}
  end

  @impl true
  def handle_event("save", %{"campaign" => params}, socket) do
    adp_id = socket.assigns.adp_id

    case attrs_from(params) do
      {:invalid_json, field} ->
        # An audience_target that does not parse must not silently become "everyone";
        # the operator's text stays in the textarea and the field is marked.
        {:noreply,
         socket
         |> assign(
           form: Map.merge(socket.assigns.form, params),
           errors: Map.put(socket.assigns.errors, field, "must be valid JSON")
         )}

      {:ok, attrs} ->
        result =
          case socket.assigns.live_action do
            :new ->
              Campaigns.create_campaign(adp_id, attrs, actor: "manager-ui")

            :edit ->
              Campaigns.update_campaign(adp_id, socket.assigns.campaign.ad_campaign_id, attrs,
                actor: "manager-ui"
              )
          end

        case result do
          {:ok, campaign} ->
            {:noreply,
             socket
             |> put_flash(:info, "Saved #{campaign.name}")
             |> push_navigate(to: "/manager/campaigns/#{campaign.ad_campaign_id}")}

          {:error, %Ecto.Changeset{} = changeset} ->
            {:noreply,
             socket
             |> assign(
               form: Map.merge(socket.assigns.form, params),
               errors: translate_errors(changeset)
             )}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, error_message(reason))}
        end
    end
  end

  def handle_event("set_status", %{"id" => id, "verb" => verb}, socket) do
    verb = String.to_existing_atom(verb)

    case Campaigns.set_campaign_status(socket.assigns.adp_id, id, verb, actor: "manager-ui") do
      {:ok, campaign} ->
        {:noreply,
         socket
         |> put_flash(:info, "#{campaign.name} #{verb}d")
         |> assign(
           campaign: campaign,
           ads: Campaigns.list_ads(socket.assigns.adp_id, %{campaign_id: id})
         )}

      {:error, :invalid_transition} ->
        {:noreply,
         put_flash(socket, :error, "That status change is not allowed from the current status")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "The change could not be applied")}
    end
  end

  def handle_event("set_ad_status", %{"id" => id, "verb" => verb}, socket) do
    verb = String.to_existing_atom(verb)

    case Campaigns.set_ad_status(socket.assigns.adp_id, id, verb, actor: "manager-ui") do
      {:ok, ad} ->
        {:noreply,
         socket
         |> put_flash(:info, "Ad #{ad.ad_ad_id} #{verb}d")
         |> reload_ads()}

      {:error, :invalid_transition} ->
        {:noreply,
         put_flash(socket, :error, "That status change is not allowed from the current status")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "The change could not be applied")}
    end
  end

  def handle_event("set_budget", %{"ad_id" => ad_id, "cap_amount" => amount}, socket) do
    adp_id = socket.assigns.adp_id

    case Campaigns.set_ad_budget(adp_id, ad_id, %{cap_amount: amount}, actor: "manager-ui") do
      {:ok, _position} ->
        {:noreply,
         socket
         |> put_flash(:info, "Budget updated")
         |> reload_ads()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  defp reload_ads(socket) do
    adp_id = socket.assigns.adp_id
    campaign_id = socket.assigns.campaign.ad_campaign_id

    assign(socket,
      ads: Campaigns.list_ads(adp_id, %{campaign_id: campaign_id}),
      ad_budgets: ad_budgets(adp_id, campaign_id)
    )
  end

  defp ad_budgets(adp_id, campaign_id) do
    adp_id
    |> Campaigns.list_ads(%{campaign_id: campaign_id})
    |> Map.new(fn ad ->
      {:ok, position} = Campaigns.ad_budget(adp_id, ad.ad_ad_id)
      {ad.ad_ad_id, position}
    end)
  end

  defp new_form_values do
    %{
      "name" => "",
      "ad_account_id" => "",
      "objective" => "reach",
      "placement" => Jason.encode!(%{"slot_ids" => ["slot1"]}, pretty: true),
      "audience_target" => Jason.encode!(%{}, pretty: true)
    }
  end

  defp form_values(campaign) do
    %{
      "name" => campaign.name || "",
      "ad_account_id" => campaign.ad_account_id || "",
      "objective" => campaign.objective || "reach",
      "placement" => Jason.encode!(campaign.placement || %{}, pretty: true),
      "audience_target" => Jason.encode!(campaign.audience_target || %{}, pretty: true)
    }
  end

  # The form speaks the API's vocabulary; the context renames what the tables
  # call things. JSON textareas are decoded here so a parse error is a form
  # error, not a crash inside the changeset.
  defp attrs_from(params) do
    with {:ok, placement} <- decode_map(params["placement"], "placement"),
         {:ok, audience_target} <- decode_map(params["audience_target"], "audience_target") do
      {:ok,
       %{
         "name" => params["name"],
         "account_id" => params["ad_account_id"],
         "objective" => params["objective"],
         "placement" => placement,
         "audience_target" => audience_target
       }}
    end
  end

  defp decode_map(text, field) when is_binary(text) do
    case Jason.decode(text) do
      {:ok, map} when is_map(map) -> {:ok, map}
      _ -> {:invalid_json, field}
    end
  end

  defp decode_map(map, _field) when is_map(map), do: {:ok, map}
  defp decode_map(_other, field), do: {:invalid_json, field}

  defp translate_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
    |> Map.new(fn {field, messages} -> {to_string(field), Enum.join(messages, ", ")} end)
  end

  defp error_message(:not_found), do: "No such campaign"
  defp error_message(:stale), do: "Modified by another request; reload and retry"
  defp error_message({:validation, message}) when is_binary(message), do: message
  defp error_message({:unknown_account, id}), do: "No such account: #{id}"
  defp error_message(_reason), do: "The change could not be applied"

  def slot_list(campaign), do: AdsProjector.slots(campaign) |> Enum.join(", ")

  @doc "The ad's bid as the operator entered it: fixed bid or paced amount."
  def bid_display(ad) do
    budget = ad.budget || %{}

    cond do
      is_number(budget["bid"]) -> "#{budget["bid"]} #{ad.cost_model}"
      is_number(budget["amount"]) -> "paced #{budget["amount"]}"
      true -> "—"
    end
  end

  @doc "The budget form's prefilled value: the cap in major units, or empty."
  def budget_value(nil), do: ""

  def budget_value(%{controlled?: false}), do: ""

  def budget_value(%{cap_micros: cap_micros}) when is_integer(cap_micros) do
    Mora.Budget.to_amount(cap_micros) |> :erlang.float_to_binary(decimals: 2)
  end

  def budget_value(_position), do: ""
end
