defmodule Mora.Pulse.CxrSup do
  use Supervisor

  @topic_suffix "mora_pulse_cxr"

  def topic(), do: "#{@topic_suffix}"
  def topic(prefix), do: "#{prefix}_#{@topic_suffix}"

  def group_id(), do: "#{@topic_suffix}_group"
  def group_id(prefix), do: "#{prefix}_#{@topic_suffix}_group"

  def which_cxr_process(p) do
    children = Supervisor.which_children(p)

    [{_id, pid, _type, [Mora.Pulse.Cxr]}] =
      Enum.filter(children, fn
        {_id, pid, _type, [Mora.Pulse.Cxr]} -> Process.alive?(pid)
        _ -> false
      end)

    pid
  end

  def which_cxr_process() do
    which_cxr_process(__MODULE__)
  end

  def start_link(opts) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_) do
    tag = Nanoid.generate()

    cxr_name = :"cxr_#{tag}"
    cachex_name = :"cachex_cxr_#{tag}"
    kafka_topic = topic(if Mix.env() == :test, do: "test", else: nil)
    kafka_group_id = group_id(if Mix.env() == :test, do: "test", else: nil)

    cxr_opts = %{
      cxr_name: cxr_name,
      cachex_name: cachex_name,
      kafka_group_id: kafka_group_id,
      kafka_topic: kafka_topic
    }

    browdway_opts = %{
      topic: kafka_topic,
      group_id: kafka_group_id,
      processors: [default: [concurrency: 10]],
      batchers: [default: [batch_size: 100, batch_timeout: 200, concurrency: 10]],
      target_process: cxr_name
    }

    children = [
      {Cachex, [cachex_name]},
      {Mora.Pulse.CxrBroadway, browdway_opts},
      {Mora.Pulse.Cxr, cxr_opts}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
