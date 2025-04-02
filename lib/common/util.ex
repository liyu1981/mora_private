defmodule Mora.Common.Util do
  def ensure(fun, retries \\ 5, interval \\ 50) do
    case fun.() do
      :ok ->
        :ok

      _ when retries > 0 ->
        Process.sleep(interval)
        ensure(fun, retries - 1, interval)

      _ ->
        raise "Expected condition was not met in time"
    end
  end
end
