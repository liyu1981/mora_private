defmodule MoraWeb.Manager.AccountsLive do
  @moduledoc """
  The ad-account list, with the inline create form — the first stop for a new
  publisher, since a campaign needs an account to exist.

  Accounts have no delivery of their own, so unlike campaigns and ads there are
  no pause/resume verbs here: deactivation is a status change made through the
  API.
  """

  use MoraWeb, :live_view

  embed_templates "accounts_live/*"

  alias Mora.Campaigns

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Accounts", form: %{"name" => "", "currency" => "USD"}, errors: %{})
     |> load()}
  end

  @impl true
  def render(assigns), do: index(assigns)

  @impl true
  def handle_event("create", %{"account" => params}, socket) do
    case Campaigns.create_account(socket.assigns.adp_id, params, actor: "manager-ui") do
      {:ok, account} ->
        {:noreply,
         socket
         |> put_flash(:info, "Created #{account.name}")
         |> assign(form: %{"name" => "", "currency" => "USD"}, errors: %{})
         |> load()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(
           form: Map.merge(socket.assigns.form, params),
           errors: changeset_errors(changeset)
         )}
    end
  end

  defp load(socket) do
    assign(socket, accounts: Campaigns.list_accounts(socket.assigns.adp_id))
  end

  defp changeset_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
    |> Map.new(fn {field, messages} -> {to_string(field), Enum.join(messages, ", ")} end)
  end
end
