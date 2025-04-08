defmodule Mora.Signal.Cxr.Db.SignalCxrTest do
  use ExUnit.Case, async: true

  alias Mora.Signal.Cxr.Db.SignalCxr
  alias Mora.Signal.Cxr.Db.SignalCxrType
  alias Mora.UtilHelper

  @table_name "signal_cxr"
  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"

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
end
