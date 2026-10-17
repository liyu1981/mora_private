defmodule Mora.Render do
  @moduledoc """
  Turns the auction result in a pipeline into the ad response returned to the caller.

  The auction decides *who wins and what they pay*; this module decides *what the
  caller actually gets*: the creative, the landing URL, and the impression/click
  tracking URLs built from the winning bid's `track_id`.

  Previously the controller returned the whole internal pipeline map — recall queries,
  internal bid objects and all — which is not something a caller can render.
  """

  alias Mora.ChRepo.SignalCxrType
  alias Mora.Creative.Format
  alias Mora.Signal.Event
  alias Mora.Tracking

  @event_path "/api/event"

  @type ad :: %{
          required(:ad_id) => String.t(),
          required(:slot_id) => String.t() | nil,
          required(:cost) => float(),
          required(:creative) => map(),
          required(:landing_url) => String.t() | nil,
          required(:track) => map(),
          optional(atom()) => term()
        }

  @doc """
  Renders the winners of `pipeline`'s auction.

  Options:
    * `:base_url` — prefix for tracking URLs; when omitted they are site-relative
      (`/api/event?...`), which is what the bundled pixel SDK expects
    * `:currency` — currency reported with the cost
    * `:source_id` — the publisher's traffic source, signed into the tracking URLs
      (`Mora.Render` cannot read the token, which lives on the conn)

  Winning bids are returned in auction order (best first).
  """
  @spec render(map(), keyword()) :: map()
  def render(pipeline, opts \\ []) do
    base_url = Keyword.get(opts, :base_url)
    currency = Keyword.get(opts, :currency, "USD")

    identity = %{
      "adp_id" => Map.get(pipeline, :adp_id),
      "source_id" => Keyword.get(opts, :source_id)
    }

    # the user/session live on the pipeline, not on the ad, and are needed by the
    # tracking pixel for frequency capping and audience analysis
    context = %{
      user_id: Map.get(pipeline, :user_id),
      session_id: Map.get(pipeline, :session_id)
    }

    results = get_in(pipeline, [:auction_results]) || %{}

    %{
      "request_id" => Map.get(results, :req_id) || Map.get(pipeline, :id),
      "currency" => currency,
      "ads" =>
        (Map.get(results, :winning_bids) || [])
        |> Enum.map(&render_bid(&1, base_url, identity, context))
    }
  end

  defp render_bid(%{bid: bid, cost: cost, track_id: track_id}, base_url, identity, context) do
    ad = Map.get(bid, :ad) || %{}

    # the ad id is carried so the budget reconciliation and the frequency cap can
    # attribute the impression
    context = Map.put(context, :ad_ad_id, Map.get(bid, :id))

    %{
      "ad_id" => Map.get(bid, :id),
      "campaign_id" => Map.get(ad, :ad_campaign_id),
      "creative_id" => Map.get(ad, :ad_creative_id),
      "slot_id" => slot_id(ad),
      "cost" => cost,
      "ecpm" => Map.get(bid, :ecpm),
      "creative" => creative(ad),
      "landing_url" => landing_url(ad),
      "track" => %{
        "impression_url" => track_url(track_id, :impression, context, base_url, identity),
        "click_url" => track_url(track_id, :click, context, base_url, identity)
      }
    }
  end

  @doc "The slot the winning ad is eligible for, preferring the campaign's own slot."
  @spec slot_id(map()) :: String.t() | nil
  def slot_id(ad) do
    placement = Map.get(ad, :placement) || %{}
    Map.get(placement, :slot_id) || Map.get(placement, "slot_id")
  end

  @doc """
  The rendered creative: the spec minus the internal recall terms, with the format
  made explicit, shaped by `Mora.Creative.Format`.
  """
  @spec creative(map()) :: map()
  def creative(ad) do
    spec =
      case Map.get(ad, :creative_spec) do
        %{} = spec -> spec
        _ -> %{}
      end

    Format.render(Map.get(ad, :format), spec)
  end

  @doc "The advertiser's landing URL."
  @spec landing_url(map()) :: String.t() | nil
  def landing_url(ad) do
    case Map.get(ad, :landing_spec) do
      %{"url" => url} -> url
      %{url: url} -> url
      _ -> nil
    end
  end

  @doc """
  Builds an event-tracking URL for `track_id`.

  The caller is expected to fire the impression URL when the ad is rendered and the
  click URL on click; `Mora.ChRepo.SignalCxr` records both. The URL carries the
  publisher identity and an HMAC signature so the pixel needs no auth header.
  """
  @spec track_url(String.t(), atom(), map(), String.t() | nil, map()) :: String.t()
  def track_url(track_id, type, context, base_url, identity \\ %{}) do
    # built through Mora.Signal.Event so the field names match what the consumer reads
    # and what Mora.Tracking signs
    params =
      Event.build(%{
        adp_id: Map.get(identity, "adp_id"),
        source_id: Map.get(identity, "source_id"),
        ad_ad_id: Map.get(context, :ad_ad_id),
        user_id: Map.get(context, :user_id),
        session_id: Map.get(context, :session_id),
        target_id: track_id,
        type: SignalCxrType.to_int(type),
        timestamp: DateTime.truncate(DateTime.utc_now(), :second) |> DateTime.to_iso8601()
      })

    params = Map.put(params, "sig", Tracking.sign(params))
    query = URI.encode_query(params)

    case base_url do
      nil -> "#{@event_path}?#{query}"
      base -> "#{String.trim_trailing(base, "/")}#{@event_path}?#{query}"
    end
  end
end
