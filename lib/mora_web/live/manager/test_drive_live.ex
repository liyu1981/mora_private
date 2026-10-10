defmodule MoraWeb.Manager.TestDriveLive do
  @moduledoc """
  The delivery test / demo page: configure an ad request, run the real auction,
  and see exactly what a serve would return — and optionally fire the tracking
  pixels and watch the ledger and analytics copy record them.

  The value over just calling `/api/ad_serve` is the *funnel*: it shows who was
  recalled, who could bid, who passed the budget filter and who won — so a
  candidate missing from the result comes with the reason it is missing. That is
  the question an operator actually has when a campaign "is not serving".

  Firing tracking is deliberate and separate. The impression and click URLs are
  the signed ones the auction produced, fetched over HTTP against this same
  endpoint — so signature verification, the producer, the consumer, the ledger
  commit and the ClickHouse write all run exactly as they would for a browser.
  Because the consumer is asynchronous, the evidence is *re-checkable* rather
  than promised: it polls a few times after firing, and a manual re-check is
  always available. What cannot be read (a serving-only node with no analytics
  store) is reported as unavailable, not as zeroes.

  Runs are real: they can reserve budget (when the toggle is on) and a fired
  impression commits spend. The page says so, so a demo is not mistaken for a
  dry run.
  """

  use MoraWeb, :live_view

  import MoraWeb.Manager.Helpers

  embed_templates "test_drive_live/*"

  alias Mora.TestDrive

  # the consumer is a Broadway pipeline behind Kafka: an event fired now may be
  # recorded within a second or two. Poll a few times, then stop — an unrecorded
  # event after that is reported as such, with a manual re-check available.
  @recheck_delays [700, 1_500, 3_000]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Test drive")
     |> assign(:params, TestDrive.default_params())
     |> assign(:fire_tracking?, false)
     |> assign(:reserve?, false)
     |> assign(:result, nil)
     |> assign(:tracking, nil)
     |> assign(:evidence, nil)
     |> assign(:checking?, false)}
  end

  # embedded templates are function components; render/1 dispatches to the one
  # for this live_action
  @impl true
  def render(assigns), do: index(assigns)

  @impl true
  def handle_event("update_form", params, socket) do
    # live merge so the toggle and the run see the current screen, not the last
    # submit; checkboxes arrive as "true" or are absent
    merged =
      socket.assigns.params
      |> Map.merge(Map.drop(params, ["fire_tracking", "reserve"]))

    {:noreply,
     socket
     |> assign(:params, merged)
     |> assign(:fire_tracking?, Map.get(params, "fire_tracking") == "true")
     |> assign(:reserve?, Map.get(params, "reserve") == "true")}
  end

  def handle_event("run", params, socket) when is_map(params) do
    # merge the submitted values too, not only what update_form caught: a submit
    # carries the whole form, and trusting change events alone could run with a
    # stale field the browser never blurred
    socket =
      socket
      |> assign(
        :params,
        Map.merge(socket.assigns.params, Map.drop(params, ["fire_tracking", "reserve"]))
      )
      # a checked checkbox arrives as "true"; an unchecked one is absent, so the
      # submit is the source of truth — falling back to the previous assign would
      # make unchecking impossible
      |> assign(:fire_tracking?, Map.get(params, "fire_tracking") == "true")
      |> assign(:reserve?, Map.get(params, "reserve") == "true")

    adp_id = socket.assigns.adp_id
    params = socket.assigns.params

    with :ok <- ensure_user_id(params),
         {:ok, _profile} <- save_profile(adp_id, params),
         {:ok, result} <- TestDrive.run_auction(adp_id, params, base_url: base_url(socket)) do
      socket =
        socket
        |> assign(:result, result)
        |> assign(:tracking, nil)
        |> assign(:evidence, nil)

      if socket.assigns.fire_tracking? and result.winners != [] do
        {:noreply, fire_and_watch(socket, result)}
      else
        {:noreply, socket}
      end
    else
      {:error, :missing_user} ->
        {:noreply,
         socket
         |> put_flash(
           :error,
           "A user_id is needed: the audience profile and the pixel are keyed to it"
         )}

      {:error, {:failed, message}} ->
        {:noreply, put_flash(socket, :error, "The auction failed: #{message}")}

      {:error, reason} ->
        {:noreply,
         put_flash(socket, :error, "Could not save the audience profile: #{inspect(reason)}")}
    end
  end

  def handle_event("recheck", _params, socket) do
    {:noreply, read_evidence(socket)}
  end

  @impl true
  def handle_info(:recheck, socket) do
    socket = read_evidence(socket)

    # keep polling while the ledger has not caught up, from a fixed set of
    # delays — an event that never lands is reported as unrecorded, not chased
    # forever. The manual re-check button is always available.
    case socket.assigns do
      %{evidence: %{ledger: []}, recheck_delays: [delay | rest]} ->
        Process.send_after(self(), :recheck, delay)
        {:noreply, assign(socket, :recheck_delays, rest)}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  # --- helpers -----------------------------------------------------------------

  defp fire_and_watch(socket, result) do
    tracking = TestDrive.fire_tracking(result.response)
    track_ids = Enum.map(result.winners, & &1.track_id)
    ad_ids = Enum.map(result.winners, & &1.ad_id)

    socket =
      socket
      |> assign(:tracking, tracking)
      |> assign(:track_ids, track_ids)
      |> assign(:ad_ids, ad_ids)
      |> read_evidence()

    # the first poll after the fixed initial one, then the rest
    case @recheck_delays do
      [] ->
        socket

      [first | rest] ->
        Process.send_after(self(), :recheck, first)
        assign(socket, :recheck_delays, rest)
    end
  end

  defp read_evidence(socket) do
    # track_ids/ad_ids are only set after a fire; a re-check before any run has
    # nothing to read, so it is a no-op rather than a KeyError
    track_ids = socket.assigns[:track_ids] || []
    ad_ids = socket.assigns[:ad_ids] || []

    if track_ids == [] do
      socket
    else
      assign(socket, :evidence, TestDrive.read_evidence(socket.assigns.adp_id, track_ids, ad_ids))
    end
  end

  # The pixel and the audience row are keyed to the user; without one nothing can
  # be attributed, so the run is refused rather than silently unattributed.
  defp ensure_user_id(params) do
    case params["user_id"] do
      id when is_binary(id) and id != "" -> :ok
      _ -> {:error, :missing_user}
    end
  end

  defp save_profile(adp_id, params) do
    # a blank gender/age means "unknown", which the filter treats as failing every
    # gender/age predicate; saving that explicitly is the honest choice
    TestDrive.save_audience_profile(adp_id, params)
  end

  # The tracking URLs are site-relative unless a base is supplied, and firing
  # needs an absolute one. The socket knows the host it is mounted on.
  defp base_url(socket) do
    case socket.host_uri do
      %URI{scheme: scheme, host: host, port: port} when is_binary(host) ->
        "#{scheme}://#{host}:#{port}"

      _ ->
        nil
    end
  end

  @doc """
  The winners, joined with their rendered creative and tracking URLs.

  The funnel winners carry atom keys (ad_id, cost, ecpm, slot_id) and the
  rendered ads carry the creative, landing URL and signed tracking URLs under
  string keys; this merges them into one atom-keyed row per winner so the table
  reads the same shape throughout.
  """
  def winner_ads(result) do
    rendered =
      result.response["ads"]
      |> List.wrap()
      |> Map.new(&{&1["ad_id"], &1})

    Enum.map(result.winners, fn winner ->
      ad = Map.get(rendered, winner.ad_id, %{})

      %{
        ad_id: winner.ad_id,
        slot_id: winner.slot_id,
        cost: winner.cost,
        ecpm: winner.ecpm,
        creative: ad["creative"] || %{},
        landing_url: ad["landing_url"],
        track: ad["track"] || %{}
      }
    end)
  end

  @doc """
  The funnel: a row per stage with its count, and any candidates that dropped
  out between stages. A candidate missing from the result is only useful if you
  can see where it left.
  """
  attr :stages, :map, required: true

  def funnel(assigns) do
    ~H"""
    <ul class="space-y-1 text-sm">
      <li class="flex justify-between"><span class="text-zinc-500">Recalled</span><span class="font-semibold text-zinc-900">{length(@stages.recalled)}</span></li>
      <li class="flex justify-between"><span class="text-zinc-500">Could bid</span><span class="font-semibold text-zinc-900">{length(@stages.bidded)}</span></li>
      <li class="flex justify-between"><span class="text-zinc-500">Passed budget</span><span class="font-semibold text-zinc-900">{length(@stages.budget_ok)}</span></li>
      <li class="flex justify-between"><span class="text-zinc-500">Won</span><span class="font-semibold text-zinc-900">{length(@stages.won)}</span></li>
    </ul>

    <div :if={@stages.dropped_budget != []} class="mt-2 text-xs text-amber-700">
      Dropped by budget: {@stages.dropped_budget |> Enum.join(", ")}
    </div>
    <div :if={@stages.dropped_no_bid != []} class="mt-2 text-xs text-amber-700">
      Could not bid: {@stages.dropped_no_bid |> Enum.join(", ")}
    </div>
    <div :if={@stages.dropped_auction != []} class="mt-2 text-xs text-amber-700">
      Lost the auction: {@stages.dropped_auction |> Enum.join(", ")}
    </div>
    """
  end

  @doc "The HTTP outcome of one fired pixel."
  attr :result, :map, required: true

  def fire_result(assigns) do
    ~H"""
    <span :if={@result.status == :ok} class="text-emerald-700">
      fired · HTTP {@result.http_status}
    </span>
    <span :if={@result.status != :ok} class="text-rose-700">
      failed: {@result.reason}
    </span>
    """
  end
end
