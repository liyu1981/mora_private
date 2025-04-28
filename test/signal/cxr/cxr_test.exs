defmodule Mora.Signal.CxrTest do
  use ExUnit.Case

  alias Mora.Signal.Cxr
  alias Mora.ChRepo.SignalCxr
  alias Mora.ChRepo.SignalCxrType
  alias Mora.UtilHelper

  @tolerance 1.0e-9

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"
  @id3 "nyJIJs-CIxNB5YE5jaXKZ"
  @id4 "bo5nqykmXdYz3QGCHur3f"
  @pixel_id "pixel1"

  use Mora.ClickhouseTestHelper, table_name: "signal_cxr"

  setup do
    {:ok, pid} = Cxr.start_link(name: :cxr_test)
    {:ok, %{cxr_test_pid: pid}}
  end

  test "add insert a new event", %{cxr_test_pid: cxr_test_pid} do
    event = %{
      "type" => "impression",
      "payload" => %{
        "adp_id" => @id2,
        "source_id" => @pixel_id,
        "target_id" => @id3,
        "timestamp" => DateTime.utc_now(:millisecond),
        "context" => %{}
      }
    }

    r = Cxr.add_event(cxr_test_pid, event)

    event = Mora.ChRepo.get_by(SignalCxr, adp_id: @id2, target_id: @id3)

    assert event != nil
    assert event.adp_id == @id2
    assert event.source_id == @pixel_id
    assert event.target_id == @id3
    assert event.type == SignalCxrType.to_int(:impression)

    UtilHelper.assert_datetime_eq_ms(event.timestamp, event.timestamp)

    assert event.context == event.context
  end

  test "get_ctr get_cvr returns the correct CTR and CVR", %{cxr_test_pid: cxr_test_pid} do
    timestamp = DateTime.utc_now(:millisecond)

    events = [
      %{
        "type" => "impression",
        "payload" => %{
          "adp_id" => @id1,
          "source_id" => @pixel_id,
          "target_id" => @id1,
          "timestamp" => timestamp,
          "context" => %{}
        }
      },
      %{
        "type" => "click",
        "payload" => %{
          "adp_id" => @id1,
          "source_id" => @pixel_id,
          "target_id" => @id1,
          "timestamp" => timestamp,
          "context" => %{}
        }
      },
      %{
        "type" => "action",
        "payload" => %{
          "adp_id" => @id1,
          "source_id" => @pixel_id,
          "target_id" => @id1,
          "timestamp" => timestamp,
          "context" => %{}
        }
      }
    ]

    for event <- events do
      Cxr.add_event(cxr_test_pid, event)
    end

    {:ok, ctr} = Cxr.get_ctr(cxr_test_pid, @id1, @id1)
    assert_in_delta(ctr, 1.0, @tolerance)

    {:ok, cvr} = Cxr.get_cvr(cxr_test_pid, @id1, @id1)
    assert_in_delta(cvr, 1.0, @tolerance)

    {:not_found, _} = Cxr.get_ctr(cxr_test_pid, @id1, @id2)
    {:not_found, _} = Cxr.get_cvr(cxr_test_pid, @id1, @id2)
  end

  test "get_ctr edge case: no impressions", %{cxr_test_pid: cxr_test_pid} do
    event = %{
      "type" => "click",
      "payload" => %{
        "adp_id" => @id1,
        "source_id" => @pixel_id,
        "target_id" => @id1,
        "timestamp" => DateTime.utc_now(:millisecond),
        "context" => %{}
      }
    }

    Cxr.add_event(cxr_test_pid, event)

    {:ok, ctr} = Cxr.get_ctr(cxr_test_pid, @id1, @id1)
    assert_in_delta(ctr, 0.0, @tolerance)
  end

  test "get_cvr edge case: no clicks", %{cxr_test_pid: cxr_test_pid} do
    event = %{
      "type" => "action",
      "payload" => %{
        "adp_id" => @id1,
        "source_id" => @pixel_id,
        "target_id" => @id1,
        "timestamp" => DateTime.utc_now(:millisecond),
        "context" => %{}
      }
    }

    Cxr.add_event(cxr_test_pid, event)

    {:ok, cvr} = Cxr.get_cvr(cxr_test_pid, @id1, @id1)
    assert_in_delta(cvr, 0.0, @tolerance)
  end
end
