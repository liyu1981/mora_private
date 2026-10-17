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
  alias Mora.Manager.Report
  alias Mora.Recall.AdsProjector

  # The fixed value sets the audience builder offers for the attribute predicates.
  # A language is free text; a segment id is free text.
  @devices ~w(mobile desktop tablet)
  @operating_systems ~w(ios android windows macos linux)
  @browsers ~w(chrome safari firefox edge)

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :audience_mode, :simple)}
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
        # an expression the builder cannot represent opens in the JSON editor
        # rather than being silently reshaped into something it is not
        audience_mode =
          case parse_audience(campaign.audience_target) do
            {:simple, _fields} -> :simple
            :unsupported -> :advanced
          end

        ads = Campaigns.list_ads(adp_id, %{campaign_id: id})

        {:noreply,
         socket
         |> assign(
           page_title: campaign.name,
           live_action: socket.assigns.live_action,
           campaign: campaign,
           form: form_values(campaign),
           audience_mode: audience_mode,
           errors: %{},
           ads: ads,
           ad_metrics: ad_metrics(adp_id, ads),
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

    case attrs_from(params, socket.assigns.audience_mode) do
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

  def handle_event("update_form", %{"campaign" => params}, socket) do
    # live tracking so the mode toggle can convert between the in-progress
    # structured fields and the JSON without discarding what is on screen
    {:noreply, assign(socket, :form, Map.merge(socket.assigns.form, params))}
  end

  def handle_event("toggle_audience", _params, socket) do
    form = socket.assigns.form

    case socket.assigns.audience_mode do
      :simple ->
        # moving to JSON: render the current structured fields as an expression
        json =
          form
          |> build_audience()
          |> Jason.encode!(pretty: true)

        {:noreply,
         socket
         |> assign(audience_mode: :advanced, form: Map.put(form, "audience_target", json))}

      :advanced ->
        # moving to fields: parse the JSON if it is one of the shapes the builder
        # can represent; otherwise stay in JSON and say why
        case parse_audience(form["audience_target"]) do
          {:simple, fields} ->
            {:noreply, socket |> assign(audience_mode: :simple, form: Map.merge(form, fields))}

          :unsupported ->
            {:noreply,
             socket
             |> put_flash(
               :error,
               "That expression uses features the form builder does not model; " <>
                 "it stays in the JSON editor"
             )}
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
    ads = Campaigns.list_ads(adp_id, %{campaign_id: campaign_id})

    assign(socket,
      ads: ads,
      ad_metrics: ad_metrics(adp_id, ads),
      ad_budgets: ad_budgets(adp_id, campaign_id)
    )
  end

  # Per-ad ledger metrics for the campaign's ads, over a 30-day window. The
  # ledger is what was billed; the fired-event counts live in the analytics copy
  # and are a different number (see Mora.Manager.DeliveryReport). Ads with no
  # spend in the window are present with zeroes, so the table has a row per ad.
  defp ad_metrics(adp_id, ads) do
    ad_ids = MapSet.new(ads, & &1.ad_ad_id)

    {:ok, window} = Report.parse_window(days_ago_iso(30), nil)

    adp_id
    |> Report.by_ad(window, 500)
    |> Enum.filter(&MapSet.member?(ad_ids, &1.id))
    |> Map.new(&{&1.id, &1})
  end

  defp days_ago_iso(days) do
    DateTime.utc_now()
    |> DateTime.add(-days * 86_400, :second)
    |> DateTime.to_iso8601()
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
    Map.merge(empty_audience(), %{
      "name" => "",
      "ad_account_id" => "",
      "objective" => "reach",
      "placement" => Jason.encode!(%{"slot_ids" => ["slot1"]}, pretty: true),
      "audience_target" => Jason.encode!(%{}, pretty: true)
    })
  end

  defp form_values(campaign) do
    fields =
      case parse_audience(campaign.audience_target) do
        {:simple, fields} ->
          fields

        :unsupported ->
          empty_audience()
      end

    Map.merge(fields, %{
      "name" => campaign.name || "",
      "ad_account_id" => campaign.ad_account_id || "",
      "objective" => campaign.objective || "reach",
      "placement" => Jason.encode!(campaign.placement || %{}, pretty: true),
      "audience_target" => Jason.encode!(campaign.audience_target || %{}, pretty: true)
    })
  end

  # The form speaks the API's vocabulary; the context renames what the tables
  # call things. In simple mode the audience is built from the structured
  # controls; in advanced mode the JSON is decoded, so a parse error is a form
  # error, not a crash inside the changeset.
  defp attrs_from(params, :simple) do
    with {:ok, placement} <- decode_map(params["placement"], "placement") do
      {:ok,
       %{
         "name" => params["name"],
         "account_id" => params["ad_account_id"],
         "objective" => params["objective"],
         "placement" => placement,
         "audience_target" => build_audience(params)
       }}
    end
  end

  defp attrs_from(params, :advanced) do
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

  # Builds the audience expression from the structured controls. The three
  # targeting functions are gender (`male`/`female`) and `age_between`; an empty
  # selection is the empty map, which the context reads as "everyone".
  #
  # A single condition is still wrapped in `and`: `Contract.to_expr` requires the
  # top level to be a combinator, so a bare `["male", []]` would be rejected.
  defp build_audience(params) do
    conditions =
      []
      |> add_gender(params["audience_gender"])
      |> add_age(params["audience_age_min"], params["audience_age_max"])
      |> add_attribute_is("device_type", params["audience_device"], @devices)
      |> add_attribute_is("os", params["audience_os"], @operating_systems)
      |> add_attribute_is("browser", params["audience_browser"], @browsers)
      |> add_attribute_text("language", params["audience_language"])
      |> add_segment(params["audience_segment"])

    if conditions == [] do
      %{}
    else
      %{"and" => conditions}
    end
  end

  defp add_gender(conditions, gender) when gender in ["male", "female"] do
    conditions ++ [[gender, []]]
  end

  defp add_gender(conditions, _gender), do: conditions

  defp add_age(conditions, min, max) do
    case {parse_int(min), parse_int(max)} do
      {min_int, max_int} when is_integer(min_int) and is_integer(max_int) ->
        conditions ++ [["age_between", [min_int, max_int]]]

      _ ->
        # a half-filled range is dropped here and caught by the form's own
        # validation before the context sees it
        conditions
    end
  end

  # A value from a known set; "any" and blank are the opt-out.
  defp add_attribute_is(conditions, attr, value, allowed) do
    if value in allowed do
      conditions ++ [["attribute_is", [attr, value]]]
    else
      conditions
    end
  end

  # A free-text value (a language code), skipped when blank.
  defp add_attribute_text(conditions, attr, value) when is_binary(value) do
    case String.trim(value) do
      "" -> conditions
      trimmed -> conditions ++ [["attribute_is", [attr, trimmed]]]
    end
  end

  defp add_attribute_text(conditions, _attr, _value), do: conditions

  defp add_segment(conditions, segment) when is_binary(segment) do
    case String.trim(segment) do
      "" -> conditions
      trimmed -> conditions ++ [["in_segment", [trimmed]]]
    end
  end

  defp add_segment(conditions, _segment), do: conditions

  defp parse_int(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp parse_int(_value), do: nil

  # Parses a stored audience expression back into the structured controls, or
  # reports that the builder cannot represent it (an `or`/`not`, an unknown
  # function, a nested shape). The builder covers the whole of the current
  # function set, so anything it cannot parse is genuinely out of its model.
  #
  # A JSON string is decoded first: after toggling to the JSON editor the form
  # carries the expression as text, and toggling back must parse that text rather
  # than report the builder cannot model a string.
  defp parse_audience(text) when is_binary(text) do
    case Jason.decode(text) do
      {:ok, decoded} -> parse_audience(decoded)
      _ -> :unsupported
    end
  end

  defp parse_audience(target) when target in [nil, %{}], do: {:simple, empty_audience()}

  defp parse_audience(%{"and" => list}) when is_list(list) do
    Enum.reduce_while(list, {:simple, empty_audience()}, fn
      ["male", []], {:simple, acc} ->
        {:cont, {:simple, %{acc | "audience_gender" => "male"}}}

      ["female", []], {:simple, acc} ->
        {:cont, {:simple, %{acc | "audience_gender" => "female"}}}

      ["age_between", [min, max]], {:simple, acc} ->
        {:cont,
         {:simple,
          %{acc | "audience_age_min" => to_string(min), "audience_age_max" => to_string(max)}}}

      ["attribute_is", ["device_type", value]], {:simple, acc} when value in @devices ->
        {:cont, {:simple, %{acc | "audience_device" => value}}}

      ["attribute_is", ["os", value]], {:simple, acc} when value in @operating_systems ->
        {:cont, {:simple, %{acc | "audience_os" => value}}}

      ["attribute_is", ["browser", value]], {:simple, acc} when value in @browsers ->
        {:cont, {:simple, %{acc | "audience_browser" => value}}}

      ["attribute_is", ["language", value]], {:simple, acc} when is_binary(value) ->
        {:cont, {:simple, %{acc | "audience_language" => value}}}

      ["in_segment", [segment]], {:simple, acc} when is_binary(segment) ->
        {:cont, {:simple, %{acc | "audience_segment" => segment}}}

      _unsupported, _acc ->
        {:halt, :unsupported}
    end)
  end

  defp parse_audience(_other), do: :unsupported

  defp empty_audience do
    %{
      "audience_gender" => "any",
      "audience_age_min" => "",
      "audience_age_max" => "",
      "audience_device" => "any",
      "audience_os" => "any",
      "audience_browser" => "any",
      "audience_language" => "",
      "audience_segment" => ""
    }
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

  @doc "Per-ad ledger delivery for the table: impressions and clicks in the window."
  def ad_delivery(nil), do: "—"

  def ad_delivery(%{events: events}) do
    "#{events.impressions} impr · #{events.clicks} clicks"
  end
end
