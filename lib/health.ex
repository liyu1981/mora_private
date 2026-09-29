defmodule Mora.Health do
  @moduledoc """
  Liveness and readiness checks.

  These answer different questions and must not be conflated:

    * **liveness** — is this process running and not wedged? A failing liveness means
      "restart me". It must not depend on anything external, or a ClickHouse blip
      would have every node restarted in a loop.
    * **readiness** — can this process serve traffic *right now*? A failing readiness
      means "take me out of the load balancer" but do not restart.

  Mora's readiness depends on Postgres and OpenSearch: without Postgres there is no
  ledger to reserve against and no campaign data, and without OpenSearch recall returns
  nothing. Redis and ClickHouse are deliberately *not* required — the pixel path
  degrades to dropped events and the frequency cap fails open, so neither should take
  the serving path out of rotation.
  """

  @checks [
    {Mora.Health, :check_postgres, [:postgres, :required]},
    {Mora.Health, :check_opensearch, [:opensearch, :required]},
    {Mora.Health, :check_redis, [:redis, :optional]},
    {Mora.Health, :check_kafka, [:kafka, :optional]},
    {Mora.Health, :check_clickhouse, [:clickhouse, :optional]}
  ]

  @doc "The liveness result: this process is up and serving HTTP."
  @spec live() :: map()
  def live do
    %{status: "ok", service: "mora", time: DateTime.utc_now()}
  end

  @doc """
  The readiness result, with one entry per dependency.

  `:status` is `"ok"` only when every *required* dependency is up; optional
  dependencies are reported so an operator can see degradation without taking the
  node out of rotation for it.
  """
  @spec ready() :: map()
  def ready do
    results = Enum.map(@checks, &run_check/1)

    required_ok? = Enum.all?(results, fn r -> r.required == false or r.status == "ok" end)

    %{
      status: if(required_ok?, do: "ok", else: "degraded"),
      time: DateTime.utc_now(),
      checks: Map.new(results, &{&1.name, &1})
    }
  end

  @doc "The HTTP status readiness should report."
  @spec status_code(map()) :: pos_integer()
  def status_code(%{status: "ok"}), do: 200
  def status_code(_result), do: 503

  defp run_check({module, fun, [name, required]}) do
    started = System.monotonic_time(:microsecond)

    {status, detail} =
      try do
        apply(module, fun, [])
      rescue
        e -> {"error", Exception.message(e)}
      catch
        _, reason -> {"error", inspect(reason)}
      end

    %{
      # string keys so the in-process shape matches the JSON a probe receives
      name: to_string(name),
      status: status,
      # :required / :optional are both truthy atoms, so this must be an explicit boolean
      required: required == :required,
      detail: detail,
      duration_ms: div(System.monotonic_time(:microsecond) - started, 1000)
    }
  end

  @doc false
  def check_postgres do
    case Mora.Repo.query("SELECT 1", []) do
      {:ok, _} -> {"ok", "reachable"}
      {:error, reason} -> {"error", inspect(reason)}
    end
  end

  @doc false
  def check_opensearch do
    case Mora.OpenSearch.get("/_cluster/health") do
      {:ok, _} -> {"ok", "reachable"}
      {:error, reason} -> {"error", inspect(reason)}
    end
  end

  # Redis backs the frequency cap, the recall page size and the runtime context. All
  # three fail soft, so this is reported but does not gate readiness.
  @doc false
  def check_redis do
    case Mora.Redix.command(["PING"]) do
      {:ok, "PONG"} -> {"ok", "reachable"}
      {:ok, other} -> {"degraded", inspect(other)}
      {:error, reason} -> {"error", inspect(reason)}
    end
  end

  @doc false
  def check_kafka do
    if Process.whereis(Mora.Signal.Producer) do
      {"ok", "producer running"}
    else
      {"error", "event producer not running"}
    end
  end

  # ClickHouse is the analytics copy only; a serve does not read it.
  @doc false
  def check_clickhouse do
    case Mora.ChRepo.query("SELECT 1", []) do
      {:ok, _} -> {"ok", "reachable"}
      {:error, reason} -> {"error", inspect(reason)}
    end
  end
end
