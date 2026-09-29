defmodule Mora.ReleaseMode do
  @moduledoc """
  Which role this process is running as.

  Mora's serving path and its pixel path are independent services that happen to ship
  in one release. A `serving` node runs the auction; a `pixel` node runs the tracking
  endpoint, the Kafka consumer, the budget sweeper and the CTR/CVR feedback loop.

  Two nodes of the same image, differing only in `MORA_RELEASE_MODE`, so each can be
  deployed, scaled and failed independently:

      serving — the auction. Needs Postgres, OpenSearch and Redis. Must NOT need
               Kafka or ClickHouse: an event pipeline outage should not take ad
               serving down.
      pixel   — the tracking path. Needs Kafka, Postgres (the ledger it commits) and
               ClickHouse (the analytics copy). Does not need OpenSearch, because it
               never recalls.

  `all` runs both, which is the local default.

  This is separation at *runtime*. Compile-time isolation — a `mora_core` /
  `mora_pixel` umbrella — remains available; see `docs/roadmap.md`.
  """

  require Logger

  @modes ~w(all serving pixel)
  @default "all"

  @doc "The configured mode, defaulting to `all`."
  @spec mode() :: String.t()
  def mode do
    case Application.get_env(:mora, :release_mode) do
      nil -> @default
      configured -> to_string(configured)
    end
  end

  @doc "The modes this build understands."
  def modes, do: @modes

  @doc "Whether to run the auction and the recall path."
  @spec serving?() :: boolean()
  def serving?, do: mode() in ["all", "serving"]

  @doc "Whether to run the tracking endpoint, consumer, sweeper and feedback loop."
  @spec pixel?() :: boolean()
  def pixel?, do: mode() in ["all", "pixel"]

  @doc """
  Validates the configured mode, logging a warning if it is not one Mora knows.

  An unknown mode would otherwise silently disable half the system, so it fails loudly
  at boot and falls back to the default.
  """
  @spec validate!() :: :ok
  def validate! do
    if mode() in @modes do
      :ok
    else
      Logger.error(
        "Unknown MORA_RELEASE_MODE #{inspect(mode())}, expected one of #{inspect(@modes)}. " <>
          "Falling back to #{inspect(@default)}; this node will serve everything."
      )

      Application.put_env(:mora, :release_mode, @default)
      :ok
    end
  end
end
