defmodule Mora.Redix do
  use GenServer
  require Logger

  defmodule RedixKeyError do
    defexception [:message, :key]

    def exception(opts) do
      msg = opts[:message] || "custom error"
      code = opts[:key] || ""
      %__MODULE__{message: msg, key: code}
    end
  end

  # Client API

  def command(command_list) do
    :poolboy.transaction(:redix_pool, fn pid ->
      Redix.command(pid, command_list)
    end)
  end

  def del(key) do
    command(["DEL", key])
  end

  def set(key, value) when is_integer(value) do
    command(["SET", key, Integer.to_string(value)])
  end

  def set(key, value) when is_float(value) do
    command(["SET", key, Float.to_string(value)])
  end

  def set(key, value) when is_boolean(value) do
    command(["SET", key, Atom.to_string(value)])
  end

  def set(key, value) do
    command(["SET", key, value])
  end

  def get_int(key) do
    case command(["GET", key]) do
      {:ok, nil} -> {:error, "not found"}
      {:ok, value} -> {:ok, String.to_integer(value)}
    end
  end

  def get_int!(key) do
    case get_int(key) do
      {:ok, value} ->
        value

      {:error, reason} ->
        raise RedixKeyError, message: "Failed to get int value: #{reason}", key: key
    end
  end

  def get(key) do
    case command(["GET", key]) do
      {:ok, nil} -> {:error, "not found"}
      {:ok, value} -> {:ok, value}
    end
  end

  def get!(key) do
    case get(key) do
      {:ok, value} ->
        value

      {:error, reason} ->
        raise RedixKeyError, message: "Failed to get value: #{reason}", key: key
    end
  end

  def get_float(key) do
    case command(["GET", key]) do
      {:ok, nil} -> {:error, "not found"}
      {:ok, value} -> {:ok, String.to_float(value)}
    end
  end

  def get_float!(key) do
    case get_float(key) do
      {:ok, value} ->
        value

      {:error, reason} ->
        raise RedixKeyError, message: "Failed to get float value: #{reason}", key: key
    end
  end

  def get_boolean(key) do
    case command(["GET", key]) do
      {:ok, nil} -> {:error, "not found"}
      {:ok, "true"} -> {:ok, true}
      {:ok, "false"} -> {:ok, false}
    end
  end

  def get_boolean!(key) do
    case get_boolean(key) do
      {:ok, value} ->
        value

      {:error, reason} ->
        raise RedixKeyError, message: "Failed to get boolean value: #{reason}", key: key
    end
  end

  def set_json(key, value) do
    command(["SET", key, Jason.encode!(value)])
  end

  def get_json(key) do
    case command(["GET", key]) do
      {:ok, nil} -> {:error, "not found"}
      {:ok, s} -> {:ok, Jason.decode!(s)}
    end
  end

  def get_json!(key) do
    case get_json(key) do
      {:ok, value} ->
        value

      {:error, reason} ->
        raise RedixKeyError, message: "Failed to get json value: #{reason}", key: key
    end
  end

  # Implementation

  def start_link(_args) do
    GenServer.start_link(__MODULE__, nil, name: __MODULE__)
  end

  def init(_) do
    host = Application.get_env(:mora, __MODULE__)[:host]
    port = Application.get_env(:mora, __MODULE__)[:port]
    database = Application.get_env(:mora, __MODULE__)[:database]
    pool_size = Application.get_env(:mora, __MODULE__)[:pool_size]
    max_overflow = Application.get_env(:mora, __MODULE__)[:max_overflow]

    poolboy_config = [
      {:name, {:local, :redix_pool}},
      {:worker_module, Redix},
      {:size, pool_size},
      {:max_overflow, max_overflow}
    ]

    children = [
      :poolboy.child_spec(:redix_pool, poolboy_config,
        host: host,
        port: port,
        database: database
      )
    ]

    opts = [strategy: :one_for_one, name: Redix.Supervisor]

    Logger.info(
      "Starting Redix pool with #{pool_size}/#{max_overflow} connections to #{host}:#{port} database #{database}"
    )

    Supervisor.start_link(children, opts)

    {:ok, %{}}
  end
end
