defmodule Mora.Pulse.Ctr do
  use GenServer

  alias Mora.Common.BST

  def get_count() do
    GenServer.call(__MODULE__, :get_count)
  end

  def add_batch(messages) do
    GenServer.cast(__MODULE__, {:add_batch, messages})
  end

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_) do
    {:ok, %{}}
  end

  @impl true
  def handle_call(:get_count, _from, state) do
    {:reply, Map.get(state, :msg_count, 0), state}
  end

  @impl true
  def handle_cast({:add_batch, messages}, state) do
    msg_count = Enum.count(messages)
    count = Map.get(state, :msg_count, 0)
    new_state = Map.put(state, :msg_count, count + msg_count)
    {:noreply, new_state}
  end
end
