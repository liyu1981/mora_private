defmodule Mora.Pulse.CtrTest do
  use ExUnit.Case, async: true

  alias Mora.Pulse.CxrBroadway
  alias Mora.Pulse.Cxr
  alias Mora.Pulse.CxrSup
  alias Mora.Pulse.KafkaHelper
  alias Mora.UtilHelper

  test "CxrBroadway topic/0" do
    assert CxrBroadway.topic() == "mora_pulse_cxr"
  end

  test "CxrBroadway topic/1" do
    assert CxrBroadway.topic("prefix") == "prefix_mora_pulse_cxr"
  end

  @tag :slow
  test "Cxr Normal" do
    {:ok, _} = CxrSup.start_link([])
    cxr_process = CxrSup.which_cxr_process()
    %{kafka_topic: test_topic, cachex_name: cachex_name} = Cxr.get_config(cxr_process)

    assert Cachex.size(cachex_name) == {:ok, 0}

    :ok = KafkaHelper.ensure_kafka_topic(test_topic)

    id = "CgImZdncxoVV_oyt8HjDq"

    assert Cxr.get_ctr(cxr_process, id) == {:not_found, 0.0}
    assert Cxr.get_cvr(cxr_process, id) == {:not_found, 0.0}

    client_id = :test_client
    hosts = Application.get_env(:mora, Mora.Pulse)[:kafka_hosts]

    :ok = :brod.start_client(hosts, client_id, _client_config = [])
    :ok = :brod.start_producer(client_id, test_topic, _producer_config = [])

    Enum.each(1..999, fn i ->
      partition = rem(i, 2)

      case rem(i, 3) do
        0 ->
          :ok =
            :brod.produce_sync(
              client_id,
              test_topic,
              partition,
              _key = "",
              Jason.encode!(%{
                type: "impression",
                payload: %{id: id, timestamp: System.system_time(:microsecond)}
              })
            )

        1 ->
          :ok =
            :brod.produce_sync(
              client_id,
              test_topic,
              partition,
              _key = "",
              Jason.encode!(%{
                type: "click",
                payload: %{id: id, timestamp: System.system_time(:microsecond)}
              })
            )

        2 ->
          :ok =
            :brod.produce_sync(
              client_id,
              test_topic,
              partition,
              _key = "",
              Jason.encode!(%{
                type: "action",
                payload: %{id: id, timestamp: System.system_time(:microsecond)}
              })
            )
      end
    end)

    assert UtilHelper.eventually(fn ->
             data = Cxr.get_data(cxr_process, id)
             # IO.inspect(data, label: "Cxr data")
             data == %{action: 333, click: 333, impression: 333}
           end)

    assert Cxr.get_ctr(cxr_process, id) == {:ok, 1.0}
    assert Cxr.get_cvr(cxr_process, id) == {:ok, 1.0}
  end
end
