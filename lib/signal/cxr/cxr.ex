defmodule Mora.Signal.Cxr do
  use GenServer

  require Logger

  alias Mora.Signal.Cxr.Db.SignalCxr
  alias Mora.Signal.Cxr.Db.SignalCxrType

  # public API

  def add_event(
        p,
        %{
          "type" => _type,
          "payload" => %{"id" => _id, "timestamp" => _ts, "context" => _ctx}
        } = event
      ) do
    GenServer.cast(p, {:add, event})
  end

  def get_ctr(p, id) do
    GenServer.call(p, {:get_ctr, id})
  end

  def get_cvr(p, id) do
    GenServer.call(p, {:get_cvr, id})
  end

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts)
  end

  # callback implementation

  @impl true
  def init(_opts) do
    {:ok, %{}}
  end

  @impl true
  def handle_cast(
        {:add,
         %{
           "type" => type,
           "payload" => %{"id" => id, "timestamp" => ts, "context" => ctx}
         } = _event},
        state
      ) do
    t = SignalCxrType.to_int(type)

    SignalCxr.add(
      %{}
      |> Map.put(:id, Nanoid.generate())
      |> Map.put(:target_id, id)
      |> Map.put(:type, t)
      |> Map.put(:timestamp, ts)
      |> Map.put(:context, ctx)
    )

    {:noreply, state}
  rescue
    KeyError ->
      Logger.error("KeyError: #{inspect(type)}")
      {:noreply, state}
  end

  @impl true
  def handle_call({:get_ctr, id}, _from, state) do
    {:reply, SignalCxr.get_ctr(id), state}
  end

  @impl true
  def handle_call({:get_cvr, id}, _from, state) do
    {:reply, SignalCxr.get_cvr(id), state}
  end

  # private functions
end
