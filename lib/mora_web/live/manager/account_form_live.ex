defmodule MoraWeb.Manager.AccountFormLive do
  @moduledoc """
  Edit an ad account's name, currency and timezone.

  Accounts are created inline on the index page; editing is rare enough to live
  on its own route. Currency changes are honest about their reach: the currency
  is the label attached to caps and spend, not a conversion — an existing cap
  keeps its numeric value, so changing USD to EUR relabels rather than converts.
  That is stated in the form rather than discovered later.
  """

  use MoraWeb, :live_view

  embed_templates "account_form_live/*"

  alias Mora.Campaigns

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket}
  end

  @impl true
  def render(assigns), do: edit(assigns)

  @impl true
  def handle_params(%{"id" => id}, _url, socket) do
    adp_id = socket.assigns.adp_id

    case Campaigns.get_account(adp_id, id) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "No such account")
         |> push_navigate(to: "/manager/accounts")}

      account ->
        {:noreply,
         socket
         |> assign(
           page_title: "Edit account",
           account: account,
           form: form_values(account),
           errors: %{}
         )}
    end
  end

  @impl true
  def handle_event("save", %{"account" => params}, socket) do
    adp_id = socket.assigns.adp_id

    case Campaigns.update_account(adp_id, socket.assigns.account.ad_account_id, params,
           actor: "manager-ui"
         ) do
      {:ok, account} ->
        {:noreply,
         socket
         |> put_flash(:info, "Saved #{account.name}")
         |> push_navigate(to: "/manager/accounts")}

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

  defp form_values(account) do
    %{
      "name" => account.name || "",
      "currency" => account.currency || "",
      "timezone" => account.timezone || ""
    }
  end

  defp translate_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
    |> Map.new(fn {field, messages} -> {to_string(field), Enum.join(messages, ", ")} end)
  end

  defp error_message(:not_found), do: "No such account"
  defp error_message(:stale), do: "Modified by another request; reload and retry"
  defp error_message({:validation, message}) when is_binary(message), do: message
  defp error_message(_reason), do: "The change could not be applied"
end
