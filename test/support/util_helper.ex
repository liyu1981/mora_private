defmodule Mora.UtilHelper do
  use ExUnit.Case, async: true

  def eventually(fun, retries \\ 100, interval \\ 500) do
    case fun.() do
      true ->
        true

      _ when retries > 0 ->
        Process.sleep(interval)
        eventually(fun, retries - 1, interval)

      _ ->
        flunk("Expected condition was not met in time")
    end
  end
end
