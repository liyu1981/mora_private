defmodule Mora.IdempotencyHelper do
  @moduledoc """
  Clears the idempotency keys a test creates.

  `POST /api/ad_serve` fingerprints requests, so two tests that use the same
  user/session/slots would replay each other's response instead of running the
  pipeline. This removes that shared state before and after each test.
  """

  defmacro __using__(_opts) do
    quote do
      setup do
        clear_idempotency_keys()

        on_exit(fn -> clear_idempotency_keys() end)

        :ok
      end

      defp clear_idempotency_keys do
        case Mora.Redix.command(["KEYS", Mora.Idempotency.key("*")]) do
          {:ok, keys} -> Enum.each(keys, &Mora.Redix.del/1)
          _ -> :ok
        end
      end
    end
  end
end
