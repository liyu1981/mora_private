defmodule Mora.ClickhouseTestHelper do
  defmacro __using__(opts) do
    quote bind_quoted: [table_name: Keyword.fetch!(opts, :table_name)] do
      setup _tags do
        pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Mora.ChRepo, shared: true)

        on_exit(fn ->
          Ecto.Adapters.SQL.query!(Mora.ChRepo, "TRUNCATE TABLE #{unquote(table_name)}", [])
          Ecto.Adapters.SQL.Sandbox.stop_owner(pid)
        end)

        :ok
      end
    end
  end
end
