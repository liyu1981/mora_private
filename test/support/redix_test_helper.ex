defmodule Mora.RedixTestHelper do
  defmacro __using__(_opts) do
    quote bind_quoted: [] do
      setup do
        Mora.Redix.command(["FLUSHDB"])
        :ok
      end
    end
  end
end
