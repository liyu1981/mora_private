defmodule MoraApi.Controllers.AdServe do
  @moduledoc """
  This is the endpoint for asking the system to return ads for list of ad slots (a.k.a, auction).
  """

  use MoraApi, :controller
  use OpenApiSpex.ControllerSpecs

  alias MoraApi.Common.ApiUtil
  alias MoraApi.Controllers.AdServeSchemas

  require Logger

  plug OpenApiSpex.Plug.CastAndValidate, render_error: MoraApi.RenderError

  tags(["auction"])

  operation :index,
    summary: "Ask the system to return ads for list of ad slots",
    request_body: {
      "auction body, must provide",
      "application/json",
      AdServeSchemas.AdServeBody
    },
    responses: [
      ok: {
        "Successful response will be a list of ad with bidding info and tracking data",
        "application/json",
        %OpenApiSpex.Schema{}
      }
    ]

  def index(
        %Plug.Conn{body_params: body_params} =
          conn,
        _params
      ) do
    [adp_id, source_id] = ApiUtil.try_get_auth_params(conn, [:mora_adp_id, :mora_source_id])

    init_pipeline =
      Map.from_struct(body_params)
      |> Map.put(:id, Nanoid.generate())
      |> Map.put(:adp_id, adp_id)
      |> Map.put_new(:auction_type, "gsp")

    request_key = Mora.Idempotency.request_key(init_pipeline)

    case Mora.Idempotency.claim(request_key) do
      {:replay, response} ->
        # a repeat of a request already served: return the original answer rather than
        # running a second auction
        conn
        |> put_resp_header("x-mora-idempotent-replay", "true")
        |> put_status(:ok)
        |> json(response)

      {:in_flight, _retry_after} ->
        conn
        |> put_resp_header("retry-after", "1")
        |> put_status(:conflict)
        |> json(%{error: "an identical request is already in progress"})

      {:fresh, token} ->
        serve(conn, init_pipeline, source_id, request_key, token)
    end
  rescue
    e in KeyError ->
      Logger.error("Key Error: #{Exception.format(:error, e, __STACKTRACE__)}")

      conn |> put_status(:bad_request) |> json(%{error: "Auth error #{e.message}"})

    e ->
      Logger.error("Ad serve error: #{Exception.format(:error, e, __STACKTRACE__)}")

      conn
      |> put_status(:internal_server_error)
      |> json(%{error: "Internal server error"})
  end

  defp serve(conn, init_pipeline, source_id, request_key, token) do
    started = System.monotonic_time()

    pipeline =
      init_pipeline
      |> Mora.Recall.recall_ads()
      |> Mora.Bidding.place_bids()
      # an ad with no budget, or one this user has already been shown too often, is
      # dropped before the auction rather than winning and then being discarded
      |> filter_by_budget()
      |> Mora.Auction.do_auction()
      # reserve after the auction: this is the authoritative check, since the
      # availability filter is only a read
      |> reserve_budget()

    response = Mora.Render.render(pipeline, base_url: base_url(conn), source_id: source_id)
    Mora.Idempotency.complete(request_key, token, response)
    emit_metrics(pipeline, response, started)

    conn
    |> put_status(:ok)
    |> json(response)
  rescue
    e ->
      # let a failed request be retried rather than replaying its failure
      Mora.Idempotency.release(request_key, token)
      reraise e, __STACKTRACE__
  end

  # An ad server that returns nothing quickly is a failure that no latency metric
  # would show, so every stage's yield is published.
  defp emit_metrics(pipeline, response, started) do
    count = length(Map.get(response, "ads", []))

    :telemetry.execute(Mora.Metrics.serve_event(), %{
      ads: %{count: count, returned: count},
      empty: count == 0
    })

    recalled = Map.get(pipeline, :ads_recalled) || []
    after_budget = Map.get(pipeline, :ads_after_budget) || recalled

    :telemetry.execute(Mora.Metrics.recall_event(), %{
      candidate: %{count: length(recalled)},
      after: %{budget_filter: %{count: length(after_budget)}}
    })

    results = Map.get(pipeline, :auction_results) || %{}

    :telemetry.execute(Mora.Metrics.auction_event(), %{
      winners: %{count: length(Map.get(results, :winning_bids) || [])},
      type: Map.get(pipeline, :auction_type)
    })

    :telemetry.execute(Mora.Metrics.serve_event() ++ [:stop], %{}, %{
      duration: System.monotonic_time() - started
    })
  end

  defp filter_by_budget(pipeline) do
    kept = Mora.Budget.Auction.filter_available(pipeline.ads_biddings, pipeline)

    Mora.Metrics.budget_event()
    |> :telemetry.execute(%{exhausted: length(pipeline.ads_biddings) - length(kept)})

    pipeline
    |> Map.put(:ads_biddings, kept)
    |> Map.put(:ads_after_budget, kept)
  end

  defp reserve_budget(pipeline) do
    results = Mora.Budget.Auction.reserve_winners(pipeline.auction_results, pipeline)
    Map.put(pipeline, :auction_results, results)
  end

  # Tracking URLs are site-relative unless the request says otherwise, which is what
  # the bundled pixel SDK expects.
  defp base_url(%Plug.Conn{} = conn) do
    case get_req_header(conn, "x-forwarded-proto") do
      [proto | _] ->
        host = conn |> get_req_header("host") |> List.first()
        "#{proto}://#{host}"

      [] ->
        nil
    end
  end
end
