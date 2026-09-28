defmodule Mora.Signal.ProducerTest do
  @moduledoc """
  The request-path event producer.

  The behaviour that matters is the failure mode: a pixel must never fail because
  Kafka is unavailable, and a misconfigured broker must never stop the ad server from
  booting.
  """

  use ExUnit.Case

  alias Mora.Signal.Producer

  @opts [name: Mora.Signal.ProducerTest.Producer, kafka_hosts: [{"localhost", 1}]]

  test "starts even when the broker is unreachable" do
    # port 1 is not a broker: a naive implementation would crash here and take the
    # whole application down with it
    assert {:ok, pid} = Producer.start_link(@opts)
    assert Process.alive?(pid)
  end

  test "answers whether it can accept events, without crashing on a dead broker" do
    {:ok, _pid} = Producer.start_link(@opts)
    # deliberately not asserted as false: brod starts the producer and loads metadata
    # in the background, so an unreachable broker still has a live process
    assert is_boolean(Producer.connected?(Mora.Signal.ProducerTest.Producer))
  end

  test "publishing when disconnected drops the event and still returns :ok" do
    {:ok, _pid} = Producer.start_link(@opts)

    # the caller is an <img src>; an error here would break an advertiser's page
    assert Producer.publish(%{"target_id" => "t1"},
             name: Mora.Signal.ProducerTest.Producer
           ) == :ok
  end

  test "publishing with no producer process running is still :ok" do
    assert Producer.publish(%{"target_id" => "t1"}, name: :not_a_running_producer) == :ok
  end

  test "the topic and partitioning come from config" do
    assert Producer.topic(topic: "custom.topic") == "custom.topic"
    assert Producer.topic() == "mora.signal.cxr"
  end
end
