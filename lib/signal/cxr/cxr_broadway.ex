defmodule Mora.Pulse.CxrBroadway do
  use Broadway

  alias Mora.Pulse.Cxr

  @topic_suffix "mora_pulse_cxr"

  def topic(), do: "#{@topic_suffix}"
  def topic(prefix), do: "#{prefix}_#{@topic_suffix}"

  def start_link(
        %{
          topic: topic,
          group_id: group_id,
          target_process: tp,
          processors: processors,
          batchers: batchers
        } = _opts
      ) do
    kafka_hosts = Application.get_env(:mora, Mora.Pulse)[:kafka_hosts]

    tag = Nanoid.generate()

    Broadway.start_link(__MODULE__,
      name: :"#{__MODULE__}_#{tag}",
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
      batchers: batchers,
      context: %{
        target_process: tp
      }
    )
  end

  @impl true
  def handle_message(_, message, _) do
    message
  end

  @impl true
  def handle_batch(_, messages, _, %{target_process: tp} = _context) do
    # IO.inspect(Enum.count(messages), label: "CxrBroadway.handle_batch")
    Cxr.add_batch(tp, messages)
    messages
  end
end
