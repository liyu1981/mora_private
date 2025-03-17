defmodule Mora.Pulse.CtrBroadway do
  use Broadway

  alias Mora.Pulse.Ctr

  @topic_suffix "mora_pulse_ctr"

  def topic(), do: "#{@topic_suffix}"
  def topic(prefix), do: "#{prefix}_#{@topic_suffix}"

  def start_link(opts) do
    kafka_hosts = Application.get_env(:mora, Mora.Pulse)[:kafka_hosts]
    topic = case opts[:prefix] do
      nil -> topic()
      prefix -> topic(prefix)
    end
    group_id = opts[:group_id] || "mora_pulse_ctr_group_1"
    processors = opts[:processors] || [
      default: [
        concurrency: 10
      ]
    ]
    batchers = opts[:batchers] || [
      default: [
        batch_size: 100,
        batch_timeout: 200,
        concurrency: 10
      ]
    ]

    Broadway.start_link(__MODULE__,
      name: __MODULE__,
      producer: [
        module:
          {BroadwayKafka.Producer,
           [
             hosts: kafka_hosts,
             group_id: group_id,
             topics: [topic]
           ]},
        concurrency: 1
      ],
      processors: processors,
      batchers: batchers
    )
  end

  @impl true
  def handle_message(_, message, _) do
    message
  end

  @impl true
  def handle_batch(_, messages, _, _) do
    Ctr.add_batch(messages)
    messages
  end
end
