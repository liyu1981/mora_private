defmodule Mora.Budget.Sweeper do
  @moduledoc """
  Returns budget held by reservations that will never be committed.

  A serve reserves budget, but the impression may never arrive: an SDK that drops
  the pixel, a user who bounces before the ad paints, a tracking URL that is blocked.
  Without a sweeper those holds would accumulate and eventually starve the
  advertiser's own campaign.

  Runs on a timer. `sweep/1` is also exposed so it can be driven by a scheduler in a
  release, and is safe to run concurrently: reservations are only touched while
  still `:reserved`.
  """

  use GenServer

  require Logger

  alias Mora.Budget

  @default_interval_ms 60_000
  @default_batch 500

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Runs one sweep and returns how many reservations were released."
  @spec sweep(integer()) :: {:ok, non_neg_integer()}
  def sweep(batch \\ @default_batch) do
    {:ok, count} = Budget.sweep_expired(batch)

    if count > 0 do
      Logger.info("Budget sweeper released #{count} expired reservation(s)")
    end

    {:ok, count}
  rescue
    e ->
      # never let a sweep failure kill the sweeper
      Logger.error("Budget sweep failed: #{Exception.message(e)}")
      {:ok, 0}
  end

  @impl true
  def init(opts) do
    interval = Keyword.get(opts, :interval_ms, default_interval_ms())
    schedule(interval)
    {:ok, %{interval: interval}}
  end

  @impl true
  def handle_info(:sweep, state) do
    sweep()
    schedule(state.interval)
    {:noreply, state}
  end

  def handle_info(_msg, state), do: {:noreply, state}

  defp schedule(interval), do: Process.send_after(self(), :sweep, interval)

  defp default_interval_ms do
    :mora
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:interval_ms, @default_interval_ms)
  end
end
