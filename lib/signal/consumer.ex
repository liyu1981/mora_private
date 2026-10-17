defmodule Mora.Signal.Consumer do
  @moduledoc """
  Drains the tracking topic and materialises both of Mora's event sinks.

  Two sinks, one pass:

    * the **authoritative** Postgres ledger, which commits the budget hold an
      impression reserved at serve time
    * the **analytics** copy in ClickHouse, which is never read for a money decision

  Redelivery cannot double-charge: a reservation can only be committed while it is
  still held, so a replayed impression is recorded at most once.

  This is where the synchronous work the request path used to do happens.
  """

  use Broadway

  require Logger

  alias Mora.Budget
  alias Mora.Budget.FrequencyCap
  alias Mora.ChRepo
  alias Mora.ChRepo.SignalCxr
  alias Mora.Signal.Event

  @default_group_id "mora_signal_consumer"
  @default_topic "mora.signal.cxr"
  @default_max_messages 500
  @default_name __MODULE__

  def start_link(opts) do
    # Broadway takes the pipeline shape here and the consumer list from init/1
    opts =
      opts
      |> Keyword.put_new(:name, @default_name)
      |> Keyword.put_new(:producer, producer_config(opts))
      |> Keyword.put_new(:processors, default: [concurrency: concurrency(opts)])

    Broadway.start_link(__MODULE__, opts)
  end

  defp producer_config(opts) do
    [
      # In broadway_kafka this "producer" is a fetch-based Kafka source: it subscribes
      # as a consumer to the topics and feeds the processors. `:topics` and `:group_id`
      # go inside the config handed to the client; `stages` is not a Broadway 1.x option.
      module:
        {BroadwayKafka.Producer,
         [
           hosts: kafka_hosts(opts),
           group_id: group_id(opts),
           topics: [topic(opts)],
           offset_reset: :earliest
         ]},
      concurrency: 1
    ]
  end

  defp kafka_hosts(_opts) do
    :mora
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:kafka_hosts, [{"localhost", 9092}])
  end

  @doc "The consumer group id, so offsets are shared across instances."
  def group_id(opts \\ []), do: Keyword.get(opts, :group_id, @default_group_id)

  @doc "The topic this consumer drains."
  def topic(opts \\ []), do: Keyword.get(opts, :topic, @default_topic)

  def init(opts) do
    consumers =
      Enum.map(0..(concurrency(opts) - 1), fn index ->
        {:"consumer_#{index}", consumer_opts(opts, index)}
      end)

    {:ok, consumers}
  end

  @impl true
  def handle_message(_processor, %{data: data} = message, _context) do
    case Jason.decode(data) do
      {:ok, payload} ->
        apply_event(payload, event_id(message))

      {:error, reason} ->
        # a malformed message is poison: acknowledging it is the only way to clear it
        Logger.error("Discarding malformed tracking event: #{inspect(reason)}")
    end

    # Broadway requires the message back, not the context: returning anything else
    # (this used to be the third argument, i.e. the context) aborts the pipeline and
    # the message is never processed.
    message
  end

  # A deterministic id from the Kafka coordinates, so a redelivery after a crash
  # overwrites the analytics row instead of duplicating it.
  defp event_id(%{metadata: %{topic: topic, partition: partition, offset: offset}}) do
    "#{topic}:#{partition}:#{offset}"
  end

  defp apply_event(payload, event_id) do
    with :ok <- write_analytics_copy(payload, event_id) do
      case Event.get(payload, "type") do
        0 -> commit_budget(payload, event_id)
        2 -> record_action(payload, event_id)
        _other -> :ok
      end
    end

    :ok
  rescue
    e ->
      # never crash the pipeline on one bad event: the whole partition would stall
      Logger.error("Failed to process tracking event #{event_id}: #{Exception.message(e)}")
      :ok
  end

  defp write_analytics_copy(payload, event_id) do
    %SignalCxr{}
    |> SignalCxr.changeset(changeset_attrs(payload, event_id))
    |> ChRepo.insert()
    |> case do
      {:ok, _record} ->
        :ok

      {:error, reason} ->
        Logger.error("Could not write analytics copy for #{event_id}: #{inspect(reason)}")
        # the ledger is authoritative, so a ClickHouse failure must not lose the event
        :ok
    end
  end

  # An impression turns the budget held at serve time into spend, and feeds the
  # frequency cap.
  defp commit_budget(payload, event_id) do
    ad_ad_id = ad_ad_id_from(payload)

    case Budget.commit(%{
           ad_ad_id: ad_ad_id,
           adp_id: Event.get(payload, "adp_id"),
           ad_campaign_id: ad_campaign_id_from(payload),
           slot_id: Event.get(payload, "slot_id"),
           request_id: Event.get(payload, "request_id"),
           # the wire name is target_id; internally the reservation is keyed by track
           track_id: Event.get(payload, "target_id"),
           source_id: Event.get(payload, "source_id"),
           user_id: Event.get(payload, "user_id"),
           event_id: event_id,
           kind: :impression
         }) do
      {:ok, :committed} ->
        record_frequency(payload, ad_ad_id)

      {:error, reason} ->
        Logger.error("Could not commit budget for #{event_id}: #{inspect(reason)}")
        :ok
    end
  end

  # An action turns no money — OCPM billed the impression — but a zero-amount row is
  # what makes realized cost per action answerable from Postgres rather than only from
  # the eventually-consistent analytics copy. Keyed on the event id, so a replayed
  # action is a no-op.
  defp record_action(payload, event_id) do
    case Budget.record_action(%{
           ad_ad_id: ad_ad_id_from(payload),
           adp_id: Event.get(payload, "adp_id"),
           ad_campaign_id: ad_campaign_id_from(payload),
           slot_id: Event.get(payload, "slot_id"),
           request_id: Event.get(payload, "request_id"),
           track_id: Event.get(payload, "target_id"),
           source_id: Event.get(payload, "source_id"),
           event_id: event_id,
           occurred_at: parse_timestamp(Event.get(payload, "timestamp"))
         }) do
      {:ok, _} ->
        :ok

      {:error, reason} ->
        Logger.error("Could not record action for #{event_id}: #{inspect(reason)}")
        :ok
    end
  end

  defp record_frequency(payload, ad_ad_id) do
    with adp_id when is_binary(adp_id) <- Event.get(payload, "adp_id"),
         ad_ad_id when is_binary(ad_ad_id) <- ad_ad_id,
         user_id when is_binary(user_id) <- Event.get(payload, "user_id") do
      FrequencyCap.record_impression(adp_id, ad_ad_id, user_id)
    else
      # an unattributed event cannot be capped against a user
      _ -> :ok
    end

    :ok
  end

  defp changeset_attrs(payload, event_id) do
    %{
      id: event_id,
      adp_id: Event.get(payload, "adp_id"),
      source_id: Event.get(payload, "source_id"),
      target_id: Event.get(payload, "target_id"),
      # already an integer on the wire
      type: Event.get(payload, "type"),
      timestamp: parse_timestamp(Event.get(payload, "timestamp")),
      user_id: Event.get(payload, "user_id"),
      session_id: Event.get(payload, "session_id"),
      context: context(payload)
    }
  end

  # the ad id travels in the event context so the ledger can be reconciled
  defp context(payload) do
    %{}
    |> maybe_put("ad_ad_id", ad_ad_id_from(payload))
    |> maybe_put("ad_campaign_id", ad_campaign_id_from(payload))
    |> maybe_put("slot_id", Map.get(payload, "slot_id"))
    |> maybe_put("request_id", Map.get(payload, "request_id"))
  end

  defp maybe_put(map, _key, value) when value in [nil, ""], do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp ad_ad_id_from(payload), do: Map.get(payload, "ad_ad_id")
  defp ad_campaign_id_from(payload), do: Map.get(payload, "ad_campaign_id")

  defp parse_timestamp(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _offset} -> dt
      _ -> DateTime.utc_now()
    end
  end

  defp parse_timestamp(_value), do: DateTime.utc_now()

  defp concurrency(opts) do
    :mora
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:concurrency, System.schedulers_online())
    |> then(&Keyword.get(opts, :concurrency, &1))
  end

  defp consumer_opts(opts, _index) do
    [
      group_id: group_id(opts),
      # all acks: an event Kafka acknowledged but dropped on a consumer restart would
      # be a lost impression and a stranded budget hold
      config: [:all],
      group_base_offset: :earliest,
      offset: :committed,
      max_messages: Keyword.get(opts, :max_messages, @default_max_messages),
      topics: [topic(opts)]
    ]
  end
end
