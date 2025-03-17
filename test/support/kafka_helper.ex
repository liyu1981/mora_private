defmodule Mora.Pulse.KafkaHelper do

  def ensure_kafka_topic(test_topic) do
    p = Path.expand(Path.join([__DIR__, "..", "..", "scripts/kafka/ensure-topic.sh"]))
    {_, 0} = System.cmd("bash", [p, test_topic], stderr_to_stdout: true)
    :ok
  end

end
