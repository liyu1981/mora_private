defmodule Mora.Signal.Cxr.Db.SignalCxrTest do
  use ExUnit.Case

  alias Mora.Signal.Cxr.Db.SignalCxr
  alias Mora.Signal.Cxr.Db.SignalCxrType
  alias Mora.UtilHelper

  @tolerance 1.0e-9

  @table_name "signal_cxr"
  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"
  @id3 "nyJIJs-CIxNB5YE5jaXKZ"
  @id4 "bo5nqykmXdYz3QGCHur3f"

  setup _tags do
    # pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Mora.ChRepo, shared: not tags[:async])
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Mora.ChRepo, shared: true)

    on_exit(fn ->
      Ecto.Adapters.SQL.query!(Mora.ChRepo, "TRUNCATE TABLE #{@table_name}", [])
      Ecto.Adapters.SQL.Sandbox.stop_owner(pid)
    end)

    :ok
  end

  test "add/1 insert a new event" do
    # Define the attributes for the new event
    attrs = %{
      id: @id1,
      target_id: @id2,
      type: SignalCxrType.to_int(:impression),
      timestamp: DateTime.utc_now(:millisecond),
      context: %{}
    }

    # Call the add function to insert the event
    {:ok, _} = SignalCxr.add(attrs)

    # Fetch the event from the database
    event = Mora.ChRepo.get(SignalCxr, @id1)

    # Assert that the event was inserted correctly
    assert event.target_id == attrs.target_id
    assert event.type == attrs.type

    UtilHelper.assert_datetime_eq_ms(event.timestamp, attrs.timestamp)

    assert event.context == attrs.context
  end

  test "get_ctr/1 get_cvr/1 returns the correct CTR and CVR" do
    # Insert some test data
    attrs1 = %{
      id: @id2,
      target_id: @id1,
      type: SignalCxrType.to_int(:impression),
      timestamp: DateTime.utc_now(:millisecond),
      context: %{}
    }

    attrs2 = %{
      id: @id3,
      target_id: @id1,
      type: SignalCxrType.to_int(:click),
      timestamp: DateTime.utc_now(:millisecond),
      context: %{}
    }

    attrs3 = %{
      id: @id4,
      target_id: @id1,
      type: SignalCxrType.to_int(:action),
      timestamp: DateTime.utc_now(:millisecond),
      context: %{}
    }

    {:ok, _} = SignalCxr.add(attrs1)
    {:ok, _} = SignalCxr.add(attrs2)
    {:ok, _} = SignalCxr.add(attrs3)

    # Test CTR
    {:ok, ctr} = SignalCxr.get_ctr(@id1)
    assert_in_delta(ctr, 1.0, @tolerance)

    # Test CVR
    {:ok, cvr} = SignalCxr.get_cvr(@id1)
    assert_in_delta(cvr, 1.0, @tolerance)

    {:not_found, _} = SignalCxr.get_ctr(@id2)
    {:not_found, _} = SignalCxr.get_cvr(@id2)
  end

  test "get_ctr/1 get_cvr/1 edge case: no impression for ctr" do
    attrs2 = %{
      id: @id3,
      target_id: @id1,
      type: SignalCxrType.to_int(:click),
      timestamp: DateTime.utc_now(:millisecond),
      context: %{}
    }

    {:ok, _} = SignalCxr.add(attrs2)

    {:ok, ctr} = SignalCxr.get_ctr(@id1)
    assert_in_delta(ctr, 0.0, @tolerance)
  end

  test "get_ctr/1 get_cvr/1 edge case: no clicks for cvr" do
    attrs3 = %{
      id: @id4,
      target_id: @id1,
      type: SignalCxrType.to_int(:action),
      timestamp: DateTime.utc_now(:millisecond),
      context: %{}
    }

    {:ok, _} = SignalCxr.add(attrs3)

    {:ok, cvr} = SignalCxr.get_cvr(@id1)
    assert_in_delta(cvr, 0.0, @tolerance)
  end
end
