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

  # Every check, and the role that needs it. A check is only required if the running
  # role depends on it, so a serving node is not taken out of rotation by a Kafka or
  # ClickHouse problem, and a pixel node is not by an OpenSearch problem.
  @checks [
    {Mora.Health, :check_postgres, [:postgres, :both, :required]},
    {Mora.Health, :check_redis, [:redis, :both, :optional]},
    {Mora.Health, :check_opensearch, [:opensearch, :serving, :required]},
    {Mora.Health, :check_kafka, [:kafka, :pixel, :optional]},
    {Mora.Health, :check_clickhouse, [:clickhouse, :pixel, :optional]}
  ]

  @doc "The liveness result: this process is up and serving HTTP."
  @spec live() :: map()
  def live do
    %{status: "ok", service: "mora", mode: Mora.ReleaseMode.mode(), time: DateTime.utc_now()}
  end

  @doc """
  The readiness result, with one entry per dependency.

  `:status` is `"ok"` only when every *required* dependency is up; optional
  dependencies are reported so an operator can see degradation without taking the
  node out of rotation for it.
  """
  @spec ready() :: map()
  def ready do
    # only check what this role actually depends on
    results = @checks |> Enum.filter(&relevant?/1) |> Enum.map(&run_check/1)

    required_ok? = Enum.all?(results, fn r -> r.required == false or r.status == "ok" end)

    %{
      status: if(required_ok?, do: "ok", else: "degraded"),
      mode: Mora.ReleaseMode.mode(),
      time: DateTime.utc_now(),
      checks: Map.new(results, &{&1.name, &1})
    }
  end

  defp relevant?({_module, _fun, [_name, role, _required]}) do
    role_enabled?(role)
  end

  defp role_enabled?(:both), do: true
  defp role_enabled?(:serving), do: Mora.ReleaseMode.serving?()
  defp role_enabled?(:pixel), do: Mora.ReleaseMode.pixel?()
  defp role_enabled?(_role), do: true

  @doc "The HTTP status readiness should report."
  @spec status_code(map()) :: pos_integer()
  def status_code(%{status: "ok"}), do: 200
  def status_code(_result), do: 503

  defp run_check({module, fun, [name, role, required]}) do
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
      role: to_string(role),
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
    cond do
      not Mora.ReleaseMode.pixel?() ->
        {"ok", "not running in this release mode"}

      Process.whereis(Mora.Signal.Producer) ->
        {"ok", "producer running"}

      true ->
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
