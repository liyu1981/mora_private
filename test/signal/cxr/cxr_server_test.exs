defmodule Mora.Signal.Cxr.CxrServerTest do
  use ExUnit.Case

  use Mora.ClickhouseTestHelper, table_name: "signal_cxr"

  alias Mora.Signal.Cxr.CxrServer

  @tolerance 1.0e-9

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"
  @pixel_id "pixel1"

  setup do
    {:ok, pid} = CxrServer.start_link(name: :cxr_server_test)
    {:ok, %{cxr_server_test_pid: pid}}
  end

  test "add_event/1 get_ctr/1 get_cvr/1 works with normal data", %{
    cxr_server_test_pid: _cxr_server_test_pid
  } do
    event = %{
      "type" => "impression",
      "payload" => %{
        "adp_id" => @id1,
        "source_id" => @pixel_id,
        "target_id" => @id2,
        "timestamp" => DateTime.utc_now(),
        "context" => %{}
      }
    }

    CxrServer.add_event(event)

    event = %{
      "type" => "click",
      "payload" => %{
        "adp_id" => @id1,
        "source_id" => @pixel_id,
        "target_id" => @id2,
        "timestamp" => DateTime.utc_now(),
        "context" => %{}
      }
    }

    CxrServer.add_event(event)

    # Check if the event was added to the database
    assert {:ok, ctr} = CxrServer.get_ctr(@id1, @id2)
    assert_in_delta(ctr, 1.0, @tolerance)

    event = %{
      "type" => "action",
      "payload" => %{
        "adp_id" => @id1,
        "source_id" => @pixel_id,
        "target_id" => @id2,
        "timestamp" => DateTime.utc_now(),
        "context" => %{}
      }
    }

    CxrServer.add_event(event)

    assert {:ok, cvr} = CxrServer.get_cvr(@id1, @id2)
    assert_in_delta(cvr, 1.0, @tolerance)
  end

  test "add_event/1 get_ctr/1 get_cvr/1 works with unnormal data", %{
    cxr_server_test_pid: _cxr_server_test_pid
  } do
    assert {:not_found, 0.0} == CxrServer.get_ctr(@id1, @id2)
    assert {:not_found, 0.0} == CxrServer.get_cvr(@id1, @id2)

    event = %{
      "type" => "click",
      "payload" => %{
        "adp_id" => @id1,
        "source_id" => @pixel_id,
        "target_id" => @id2,
        "timestamp" => DateTime.utc_now(),
        "context" => %{}
      }
    }

    CxrServer.add_event(event)

    assert {:ok, 0.0} == CxrServer.get_ctr(@id1, @id2)
    assert {:ok, 0.0} == CxrServer.get_cvr(@id1, @id2)
  end
end
