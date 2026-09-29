defmodule Mora.Metrics do
  @moduledoc """
  The measurements the ad server is actually judged on.

  The Phoenix scaffold tracks request latency. It says nothing about whether Mora is
  working: an ad server that returns an empty response 4 times out of 5 has a fast
  endpoint and no revenue. These metrics cover that gap — recall yield, win rate,
  budget exhaustion, event lag — so a regression shows up as a number rather than as a
  quiet loss of money.

  The events are emitted from the pipeline; the metrics here are what a reporter
  (LiveDashboard, StatsD, Prometheus) should export.
  """

  import Telemetry.Metrics

  @events [:mora, :ad_serve]
  @recall [:mora, :recall]
  @auction [:mora, :auction]
  @budget [:mora, :budget]
  @signal [:mora, :signal]

  @doc "The event name emitted when a serve completes."
  def serve_event, do: @events

  @doc "The event name emitted during recall."
  def recall_event, do: @recall

  @doc "The event name emitted after an auction."
  def auction_event, do: @auction

  @doc "The event name emitted for a budget decision."
  def budget_event, do: @budget

  @doc "The event name emitted by the event pipeline."
  def signal_event, do: @signal

  def metrics do
    [
      # --- serving -------------------------------------------------------------
      # how long a serve took, and how big the candidate set was
      summary(@events ++ [:stop],
        unit: {:native, :millisecond},
        description: "end-to-end ad serve latency"
      ),
      last_value(@events ++ [:ads, :returned],
        description: "ads returned in the last serve"
      ),
      counter(@events ++ [:ads, :returned, :count],
        description: "ads served"
      ),
      counter(@events ++ [:empty],
        description: "serves that returned no ad at all"
      ),

      # --- recall --------------------------------------------------------------
      # recall yield is the number that matters: a lower number with the same
      # candidate count means the filters are eating good inventory
      last_value(@recall ++ [:candidate, :count],
        description: "candidates returned by recall"
      ),
      last_value(@recall ++ [:after, :budget_filter, :count],
        description: "candidates left after the budget filter"
      ),
      last_value(@recall ++ [:after, :audience_filter, :count],
        description: "candidates left after audience targeting"
      ),
      counter(@recall ++ [:dropped],
        description: "ads dropped during recall",
        tags: [:reason]
      ),

      # --- auction -------------------------------------------------------------
      last_value(@auction ++ [:winners, :count],
        description: "winners in the last auction"
      ),
      last_value(@auction ++ [:type],
        description: "the auction type that produced the last result"
      ),
      counter(@auction ++ [:errors], description: "auctions that failed"),

      # --- budget --------------------------------------------------------------
      # budget exhaustion is the number to alert on: it is money left on the table
      counter(@budget ++ [:reserved], description: "budget reservations taken"),
      counter(@budget ++ [:committed], description: "budget holds committed to spend"),
      counter(@budget ++ [:released], description: "budget holds released"),
      counter(@budget ++ [:exhausted], description: "ads skipped for want of budget"),
      last_value(@budget ++ [:available, :micros],
        description: "budget still available for the ad last considered"
      ),

      # --- signal --------------------------------------------------------------
      # lag is the health signal for the pixel path; a growing lag means events are
      # being dropped or the consumer cannot keep up
      last_value(@signal ++ [:produce, :lag, :milliseconds],
        description: "how long publishing an event took"
      ),
      counter(@signal ++ [:dropped], description: "tracking events dropped"),
      last_value(@signal ++ [:consumer, :lag, :count],
        description: "messages the consumer is behind"
      ),
      counter(@signal ++ [:errors], description: "event pipeline failures")
    ]
  end
end
