defmodule Mora.Pulse.CtrTest do
  use ExUnit.Case, async: true
  alias Mora.Pulse.CtrBroadway
  alias Mora.Pulse.Ctr

  alias Mora.Pulse.KafkaHelper

  test "CtrBroadway topic/0" do
    assert CtrBroadway.topic() == "mora_pulse_ctr"
  end

  test "CtrBroadway topic/1" do
    assert CtrBroadway.topic("prefix") == "prefix_mora_pulse_ctr"
  end

  test "CtrBroadway start_link/1" do
    prefix = "test"
    test_topic = CtrBroadway.topic(prefix)

    :ok = KafkaHelper.ensure_kafka_topic(test_topic)

    opts = [
      prefix: prefix,
    ]
    {:ok, _pid} = CtrBroadway.start_link(opts)
    {:ok, _pid} = Ctr.start_link([])

    client_id = :test_client
    hosts = [localhost: 9092]

    :ok = :brod.start_client(hosts, client_id, _client_config=[])
    :ok = :brod.start_producer(client_id, test_topic, _producer_config = [])

    Enum.each(1..1000, fn i ->
      partition = rem(i, 2)
      :ok = :brod.produce_sync(client_id, test_topic, partition, _key = "", "#{i}")
    end)

    Process.sleep(5_000)

    count = Ctr.get_count()
    IO.inspect(count, label: "msg count")
  end
end
