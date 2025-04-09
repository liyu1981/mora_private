defmodule Mora.Signal.Cxr.CxrServerTest do
  use ExUnit.Case

  use Mora.ClickhouseTestHelper, table_name: "signal_cxr"

  alias Mora.Signal.Cxr.CxrServer

  @tolerance 1.0e-9

  @id1 "CgImZdncxoVV_oyt8HjDq"

  test "add_event/1 get_ctr/1 get_cvr/1 works with normal data" do
    event = %{
      "type" => "impression",
      "payload" => %{"id" => @id1, "timestamp" => DateTime.utc_now(), "context" => %{}}
    }

    :ok = CxrServer.add_event(event)

    event = %{
      "type" => "click",
      "payload" => %{"id" => @id1, "timestamp" => DateTime.utc_now(), "context" => %{}}
    }

    :ok = CxrServer.add_event(event)

    # Check if the event was added to the database
    assert {:ok, ctr} = CxrServer.get_ctr(@id1)
    assert_in_delta(ctr, 1.0, @tolerance)

    event = %{
      "type" => "action",
      "payload" => %{"id" => @id1, "timestamp" => DateTime.utc_now(), "context" => %{}}
    }

    :ok = CxrServer.add_event(event)

    assert {:ok, cvr} = CxrServer.get_cvr(@id1)
    assert_in_delta(cvr, 1.0, @tolerance)
  end

  test "add_event/1 get_ctr/1 get_cvr/1 works with unnormal data" do
    assert {:not_found, 0.0} == CxrServer.get_ctr(@id1)
    assert {:not_found, 0.0} == CxrServer.get_cvr(@id1)

    event = %{
      "type" => "click",
      "payload" => %{"id" => @id1, "timestamp" => DateTime.utc_now(), "context" => %{}}
    }

    :ok = CxrServer.add_event(event)

    assert {:ok, 0.0} == CxrServer.get_ctr(@id1)
    assert {:ok, 0.0} == CxrServer.get_cvr(@id1)
  end
end
