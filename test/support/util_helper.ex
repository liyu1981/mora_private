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

  def assert_datetime_eq_ms(left, right) do
    left_naive =
      case left do
        %DateTime{} -> DateTime.to_naive(left)
        %NaiveDateTime{} -> left
      end

    right_naive =
      case right do
        %DateTime{} -> DateTime.to_naive(right)
        %NaiveDateTime{} -> right
      end

    assert NaiveDateTime.truncate(left_naive, :millisecond) ==
             NaiveDateTime.truncate(right_naive, :millisecond)
  end
end
