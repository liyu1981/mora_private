defmodule Mora.Signal.Cxr do
  use GenServer

  require Logger

  alias Mora.Signal.Cxr.Db.SignalCxr

  # public API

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
           "type" => "impression",
           "payload" => %{"id" => _, "timestamp" => _, "context" => _} = payload
         }},
        state
      ) do
    # SignalCxr.insert()

    {:noreply, state}
  end

  # private functions
end
