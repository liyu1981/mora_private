defmodule Mora.Signal.Supervisor do
  @moduledoc """
  Supervises the event pipeline's long-lived processes.

  Only the consumer lives here. The producer runs in the serving application,
  because the request path needs it, while the consumer belongs to the pixel service
  once the two are split (see `docs/roadmap.md` D1).
  """

  use Supervisor

  def start_link(init_arg) do
    Supervisor.start_link(__MODULE__, init_arg, name: __MODULE__)
  end

  @impl true
  def init(_init_arg) do
    children = [
      {Mora.Signal.Consumer, []}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
