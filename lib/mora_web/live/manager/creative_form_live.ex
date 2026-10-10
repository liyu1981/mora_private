defmodule MoraWeb.Manager.CreativeFormLive do
  @moduledoc """
  Create and edit a creative: its name and the renderable spec.

  The spec is edited through structured fields for the keys the render path and
  recall actually read — image, headline, body, keywords, categories — rather
  than a raw JSON blob. `Mora.Render.creative/1` passes everything *except*
  keywords and categories through to the caller, so those two are the recall
  terms and the rest is the ad's content.

  A creative's spec may carry keys this form does not model. On edit those are
  preserved and merged back under the structured fields, so opening a creative
  and saving it without changes cannot silently delete a field the form does not
  know about. That is the honest trade for a structured form over a free-form
  map: what the form cannot represent, it must not destroy.
  """

  use MoraWeb, :live_view

  embed_templates "creative_form_live/*"

  alias Mora.Campaigns

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket}
  end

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

    case Campaigns.get_creative(adp_id, id) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "No such creative")
         |> push_navigate(to: "/manager/creatives")}

      creative ->
        {:noreply,
         socket
         |> assign(
           page_title: "Edit creative",
           creative: creative,
           form: form_values(creative),
           errors: %{}
         )}
    end
  end

  def handle_params(_params, _url, socket) do
    {:noreply,
     socket
     |> assign(
       page_title: "New creative",
       live_action: :new,
       creative: nil,
       form: new_form_values(),
       accounts: Campaigns.list_accounts(socket.assigns.adp_id),
       errors: %{}
     )}
  end

  @impl true
  def handle_event("save", %{"creative" => params}, socket) do
    adp_id = socket.assigns.adp_id
    spec = spec_from(params, socket.assigns.creative)

    attrs = %{
      "name" => params["name"],
      "account_id" => params["ad_account_id"],
      "creative_spec" => spec
    }

    result =
      case socket.assigns.live_action do
        :new ->
          Campaigns.create_creative(adp_id, attrs, actor: "manager-ui")

        :edit ->
          Campaigns.update_creative(adp_id, socket.assigns.creative.ad_creative_id, attrs,
            actor: "manager-ui"
          )
      end

    case result do
      {:ok, creative} ->
        {:noreply,
         socket
         |> put_flash(:info, "Saved #{creative.name}")
         |> push_navigate(to: "/manager/creatives")}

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

  defp new_form_values do
    %{
      "name" => "",
      "ad_account_id" => "",
      "image" => "",
      "headline" => "",
      "body" => "",
      "keywords" => "",
      "categories" => ""
    }
  end

  defp form_values(creative) do
    spec = creative.creative_spec || %{}

    %{
      "name" => creative.name || "",
      "ad_account_id" => creative.ad_account_id || "",
      "image" => spec["image"] || "",
      "headline" => spec["headline"] || "",
      "body" => spec["body"] || "",
      "keywords" => spec["keywords"] |> List.wrap() |> Enum.join(", "),
      "categories" => spec["categories"] |> List.wrap() |> Enum.join(", ")
    }
  end

  # Builds the spec map: the structured fields become the common keys, comma
  # lists become arrays, and any keys already on the creative that the form does
  # not model are carried through. Blank structured fields are omitted rather than
  # stored as empty strings, so a creative does not accumulate "" values that
  # render as empty boxes.
  defp spec_from(params, existing) do
    base = if existing, do: existing.creative_spec || %{}, else: %{}

    base
    |> put_present("image", params["image"])
    |> put_present("headline", params["headline"])
    |> put_present("body", params["body"])
    |> put_list("keywords", params["keywords"])
    |> put_list("categories", params["categories"])
  end

  defp put_present(spec, _key, value) when value in [nil, ""], do: spec
  defp put_present(spec, key, value), do: Map.put(spec, key, value)

  defp put_list(spec, key, value) when value in [nil, ""], do: Map.delete(spec, key)

  defp put_list(spec, key, value) when is_binary(value) do
    terms =
      value
      |> String.split(",")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    Map.put(spec, key, terms)
  end

  defp translate_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
    |> Map.new(fn {field, messages} -> {to_string(field), Enum.join(messages, ", ")} end)
  end

  defp error_message(:not_found), do: "No such creative"
  defp error_message(:stale), do: "Modified by another request; reload and retry"
  defp error_message({:validation, message}) when is_binary(message), do: message
  defp error_message({:unknown_account, id}), do: "No such account: #{id}"
  defp error_message(_reason), do: "The change could not be applied"
end
