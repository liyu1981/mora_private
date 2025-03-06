defmodule Mora.Redix do
  @pool_size 5

  require Logger

  def child_spec(_args) do
    host = Application.get_env(:mora, __MODULE__)[:host]
    port = Application.get_env(:mora, __MODULE__)[:port]
    database = Application.get_env(:mora, __MODULE__)[:database]

    Logger.info(
      "Starting Redix pool with #{@pool_size} connections to #{host}:#{port} database #{database}"
    )

    children =
      for index <- 0..(@pool_size - 1) do
        Supervisor.child_spec(
          {Redix,
           [
             name: :"redix_#{index}",
             host: host,
             port: port,
             database: database
           ]},
          id: {Redix, index}
        )
      end

    %{
      id: RedixSupervisor,
      type: :supervisor,
      start: {Supervisor, :start_link, [children, [strategy: :one_for_one]]}
    }
  end

  def command(command) do
    Redix.command(:"redix_#{random_index()}", command)
  end

  defp random_index do
    Enum.random(0..(@pool_size - 1))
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

  def get(key) do
    case command(["GET", key]) do
      {:ok, nil} -> {:error, "not found"}
      {:ok, value} -> {:ok, value}
    end
  end

  def get_float(key) do
    case command(["GET", key]) do
      {:ok, nil} -> {:error, "not found"}
      {:ok, value} -> {:ok, String.to_float(value)}
    end
  end

  def get_boolean(key) do
    case command(["GET", key]) do
      {:ok, nil} -> {:error, "not found"}
      {:ok, "true"} -> {:ok, true}
      {:ok, "false"} -> {:ok, false}
    end
  end
end
