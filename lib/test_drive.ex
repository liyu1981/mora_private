defmodule Mora.TestDrive do
  @moduledoc """
  Runs the real ad-serving pipeline against configurable parameters, and reports
  what happened — including the tracking events it fires and what the ledger and
  the analytics copy recorded afterwards.

  This is the operator's delivery test: not a simulation, but the same
  recall → bid → budget-filter → auction → render path `/api/ad_serve` runs, so
  what this page shows is what a real request would get. Two consequences worth
  stating plainly:

    * **The audience profile is a real `ad_users` row.** The audience filter
      reads it by `user_id`, so `save_audience_profile/2` upserts the row before
      the auction — the profile you configure is the profile that is matched,
      not a local override.
    * **Firing tracking is a real pixel fire.** The impression and click URLs are
      the signed ones `Mora.Render` produced, fetched over HTTP against the
      running endpoint — signature verification, the producer, the consumer, the
      ledger commit and the ClickHouse write all happen exactly as they would for
      a browser. What comes back is read from those stores, never simulated.

  The pipeline is reused rather than the controller, so three things stay true:
  telemetry metrics are not polluted by test runs, and the idempotency and
  rate-limit guards — which exist to protect real serves — do not apply to a
  deliberate test.

  One knob governs money: `reserve`. A real serve reserves budget for its winners;
  a test that reserved on every run would drain the advertiser's cap through
  clicking. Off by default, the auction still *filters* by available budget (so
  the result is realistic), but holds nothing — and a fired impression is then
  recorded at zero cost, because there was no reservation to commit. Turn it on
  to watch a hold convert to spend.
  """

  require Logger

  import Ecto.Query

  alias Mora.Auction
  alias Mora.Bidding
  alias Mora.Budget
  alias Mora.Budget.Auction, as: BudgetAuction
  alias Mora.ChRepo
  alias Mora.Recall
  alias Mora.Recall.RuntimeParams
  alias Mora.Render
  alias Mora.Repo
  alias Mora.Repo.AdSpendLedger
  alias Mora.Repo.AdUser

  @source_id "test-drive"

  @doc "The source_id a test-drive is attributed to, in the ledger and the pixel."
  def source_id, do: @source_id

  @doc "The form's starting values: a fresh user/session so each run is its own user."
  def default_params do
    %{
      "slots" => "slot1",
      "objective" => "reach",
      "recall_type" => "keyword",
      "recall_expr" => "",
      "user_id" => Nanoid.generate(),
      "session_id" => Nanoid.generate(),
      "auction_type" => "gsp",
      "gender" => "",
      "age_min" => "",
      "age_max" => "",
      "reserve" => false
    }
  end

  @doc """
  Upserts the audience profile the filter will match against.

  The profile lives in `ad_users`, keyed by `(adp_id, user_id)` — the exact row
  `Mora.Recall.AudienceUserContext` reads. A blank gender or age is stored as
  NULL, which fails every gender/age predicate: a user with no known gender does
  not match a male-targeted campaign. That is the honest meaning of "unknown", and
  the UI says so rather than implying an empty profile matches everything.
  """
  @spec save_audience_profile(String.t(), map()) :: {:ok, Ecto.Schema.t()} | {:error, term()}
  def save_audience_profile(adp_id, attrs) do
    row = %{
      adp_id: adp_id,
      user_id: attrs["user_id"],
      gender: blank_to_nil(attrs["gender"]),
      age_min: parse_int(attrs["age_min"]),
      age_max: parse_int(attrs["age_max"])
    }

    # on_conflict wants a keyword list; only the profile columns are touched, so
    # the keys are fixed and cannot carry an injection
    on_conflict =
      [set: [gender: row.gender, age_min: row.age_min, age_max: row.age_max]]

    %AdUser{}
    |> AdUser.changeset(row)
    |> Repo.insert(on_conflict: on_conflict, conflict_target: [:adp_id, :user_id])
  end

  @doc """
  Runs the real pipeline for the configured parameters.

  Returns the funnel at every stage — who was recalled, who could bid, who
  passed the budget filter, who won — so an operator can see *where* a candidate
  dropped rather than only that it is missing from the result. Also returns the
  rendered response (with the signed tracking URLs) and each winner's track_id,
  which is what tracking fires and evidence is read back by.
  """
  @spec run_auction(String.t(), map(), keyword()) :: {:ok, map()} | {:error, term()}
  def run_auction(adp_id, params, opts \\ []) do
    with :ok <- recall_ready() do
      request_id = Nanoid.generate()

      pipeline =
        %{
          id: request_id,
          adp_id: adp_id,
          objective: params["objective"] || "reach",
          recall: recall_spec(params),
          slots: parse_slots(params["slots"]),
          user_id: params["user_id"],
          session_id: params["session_id"],
          auction_type: params["auction_type"] || "gsp"
        }
        |> Recall.recall_ads()
        |> Bidding.place_bids()
        # capture the bidders *before* the budget filter: filter_by_budget
        # overwrites :ads_biddings with the kept subset (as the serve path does),
        # so reading it afterwards would make "could bid" and "passed budget"
        # always equal and hide every budget drop
        |> capture_bidders()
        |> filter_by_budget()
        |> Auction.do_auction()

      pipeline = maybe_reserve(pipeline, params["reserve"])

      winners = winners_of(pipeline)

      response =
        Render.render(pipeline, base_url: Keyword.get(opts, :base_url), source_id: @source_id)

      {:ok,
       %{
         request_id: request_id,
         funnel: funnel(pipeline, winners),
         response: response,
         winners: winners,
         budget_before: budget_snapshot(adp_id, Enum.map(winners, & &1.ad_id)),
         reserved?: params["reserve"] == true
       }}
    end
  rescue
    e ->
      # a test drive that crashes tells the operator nothing; report the real
      # failure so they can fix the environment (an unseeded Redis, a dead
      # OpenSearch) rather than guess
      Logger.warning("test drive failed: #{Exception.message(e)}")
      {:error, {:failed, Exception.message(e)}}
  end

  @doc """
  Fires the signed impression and click pixels for each rendered ad, over HTTP
  against the running endpoint.

  Returns one entry per ad with the HTTP status of each fire. A fire that could
  not reach the endpoint reports the error rather than raising: a demo tool that
  cannot reach itself should say so, not disappear.
  """
  @spec fire_tracking(map()) :: [map()]
  def fire_tracking(%{"ads" => ads}) when is_list(ads) do
    Enum.map(ads, fn ad ->
      impression = fetch_track(ad, "impression_url")
      click = fetch_track(ad, "click_url")

      %{
        ad_id: ad["ad_id"],
        impression: fire_one(impression),
        click: fire_one(click)
      }
    end)
  end

  def fire_tracking(_response), do: []

  @doc """
  Reads back what was recorded for a set of track ids: the analytics events, the
  ledger rows, and the current budget position of the ads involved.

  The consumer is asynchronous — an event fired a moment ago may not be recorded
  yet — so this is a *re-checkable* read rather than a promise. The ledger is
  authoritative; the ClickHouse counts are eventually consistent and say so via
  `analytics_available?` (false when the analytics store is not on this node).
  """
  @spec read_evidence(String.t(), [String.t()], [String.t()]) :: map()
  def read_evidence(adp_id, track_ids, ad_ids) do
    %{
      events: analytics_counts(adp_id, track_ids),
      ledger: ledger_rows(adp_id, track_ids),
      budget: budget_snapshot(adp_id, ad_ids),
      consistent: false
    }
  end

  ## Internals

  # Recall reads its page size from Redis; `mix mora.bootstrap` seeds it. A node
  # that has not run it cannot recall, and saying so beats a stack trace.
  defp recall_ready do
    RuntimeParams.get_recall_batch_size!()
    :ok
  rescue
    _ -> {:error, :recall_not_seeded}
  end

  defp recall_spec(params) do
    type = params["recall_type"] || "keyword"

    expr =
      params["recall_expr"]
      |> to_string()
      |> String.split(",", trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    %{type: type, expr: expr}
  end

  defp parse_slots(slots) do
    slots
    |> to_string()
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp filter_by_budget(pipeline) do
    kept = BudgetAuction.filter_available(pipeline.ads_biddings, pipeline)

    pipeline
    |> Map.put(:ads_biddings, kept)
    |> Map.put(:ads_after_budget, kept)
  end

  defp capture_bidders(pipeline) do
    Map.put(pipeline, :ads_bidded, pipeline.ads_biddings)
  end

  # Reserving is what a real serve does; a test that did it every run would drain
  # the cap, so it is opt-in. Off, the auction still filters on available budget —
  # the result stays realistic — it just holds nothing.
  defp maybe_reserve(pipeline, true) do
    results = BudgetAuction.reserve_winners(pipeline.auction_results, pipeline)
    Map.put(pipeline, :auction_results, results)
  end

  defp maybe_reserve(pipeline, _reserve), do: pipeline

  # The funnel: every stage's ad ids, and which candidates dropped out between
  # stages. A candidate missing from the result is only useful if you can see
  # whether it never recalled, could not bid, ran out of budget, or lost.
  defp funnel(pipeline, winners) do
    recalled = Enum.map(pipeline.ads_recalled || [], & &1.aid)
    bidded = Enum.map(Map.get(pipeline, :ads_bidded) || [], & &1.bid.id)
    budget_ok = Enum.map(Map.get(pipeline, :ads_after_budget) || [], & &1.bid.id)
    won = Enum.map(winners, & &1.ad_id)

    %{
      recalled: recalled,
      bidded: bidded,
      budget_ok: budget_ok,
      won: won,
      dropped_no_bid: recalled -- bidded,
      dropped_budget: bidded -- budget_ok,
      dropped_auction: budget_ok -- won
    }
  end

  defp winners_of(pipeline) do
    results = Map.get(pipeline, :auction_results) || %{}

    (Map.get(results, :winning_bids) || [])
    |> Enum.map(fn winner ->
      %{
        ad_id: winner.bid.id,
        track_id: winner.track_id,
        cost: winner.cost,
        ecpm: winner.bid[:ecpm],
        slot_id: slot_of(winner)
      }
    end)
  end

  defp slot_of(winner) do
    ad = Map.get(winner.bid, :ad) || %{}

    Map.get(ad, :placement)
    |> case do
      %{slot_id: slot} -> slot
      %{"slot_id" => slot} -> slot
      _ -> nil
    end
  end

  defp budget_snapshot(adp_id, ad_ids) do
    Map.new(ad_ids, fn ad_id ->
      case Budget.cap(ad_id, adp_id) do
        nil ->
          {ad_id, %{controlled?: false}}

        cap ->
          {ad_id,
           %{
             controlled?: true,
             cap_micros: cap.cap_micros,
             spent_micros: cap.spent_micros,
             reserved_micros: cap.reserved_micros
           }}
      end
    end)
  end

  defp fetch_track(ad, key) do
    case ad do
      %{"track" => %{} = track} -> Map.get(track, key)
      _ -> nil
    end
  end

  defp fire_one(nil), do: %{status: :error, reason: "no tracking url"}

  defp fire_one(url) when is_binary(url) do
    # a seam, like :ads_indexer: the real fire is an HTTP GET against this
    # endpoint, and tests swap it rather than mock Finch — Snap shares the Finch
    # pool for its own HTTP, so mocking Finch would break recall too
    pixel_firer().(url)
  rescue
    e -> %{status: :error, reason: Exception.message(e)}
  end

  defp pixel_firer, do: Application.get_env(:mora, :pixel_firer, &default_fire/1)

  defp default_fire(url) do
    case Finch.request(Finch.build(:get, url), Mora.Finch, receive_timeout: 5_000) do
      {:ok, %Finch.Response{status: status}} -> %{status: :ok, http_status: status}
      {:error, reason} -> %{status: :error, reason: inspect(reason)}
    end
  end

  # The analytics copy lives on the pixel path; a serving-only node has no
  # ClickHouse. Degrade to a marker rather than raising — the ledger rows below
  # are still the authoritative record.
  defp analytics_counts(_adp_id, []),
    do: %{impressions: 0, clicks: 0, actions: 0, available?: false}

  defp analytics_counts(adp_id, track_ids) do
    if Process.whereis(ChRepo) do
      %{rows: rows} =
        ChRepo.query!(
          """
          SELECT type, count() FROM signal_cxr
          WHERE adp_id = {p1:String} AND target_id IN {p2:Array(String)}
          GROUP BY type
          """,
          %{p1: adp_id, p2: track_ids}
        )

      counts =
        Enum.reduce(rows, %{impressions: 0, clicks: 0, actions: 0}, fn [type, count], acc ->
          Map.update(acc, event_key(type), count, &(&1 + count))
        end)

      Map.put(counts, :available?, true)
    else
      %{impressions: 0, clicks: 0, actions: 0, available?: false}
    end
  rescue
    e ->
      Logger.warning("test-drive analytics read failed: #{Exception.message(e)}")
      %{impressions: 0, clicks: 0, actions: 0, available?: false}
  end

  # signal_cxr.type is 0/1/2 for impression/click/action
  defp event_key(0), do: :impressions
  defp event_key(1), do: :clicks
  defp event_key(2), do: :actions
  defp event_key(_other), do: :other

  defp ledger_rows(_adp_id, []), do: []

  defp ledger_rows(adp_id, track_ids) do
    Repo.all(
      from l in AdSpendLedger,
        where: l.adp_id == ^adp_id and l.track_id in ^track_ids,
        order_by: [asc: l.id],
        select: %{kind: l.kind, amount_micros: l.amount_micros, track_id: l.track_id}
    )
  end

  defp blank_to_nil(value) when value in [nil, ""], do: nil
  defp blank_to_nil(value), do: value

  defp parse_int(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp parse_int(value) when is_integer(value), do: value
  defp parse_int(_other), do: nil
end
