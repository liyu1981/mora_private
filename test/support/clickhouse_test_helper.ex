defmodule Mora.ClickhouseTestHelper do
  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox

  defmacro __using__(opts) do
    quote bind_quoted: [table_name: Keyword.fetch!(opts, :table_name)] do
      setup _tags do
        pid = Sandbox.start_owner!(Mora.ChRepo, shared: true)

        on_exit(fn ->
          SQL.query!(Mora.ChRepo, "TRUNCATE TABLE #{unquote(table_name)}", [])
          Sandbox.stop_owner(pid)
        end)

        :ok
      end
    end
  end
end
