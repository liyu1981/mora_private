defmodule Mora.OpenSearchTestHelper do
  defmacro __using__(opts) do
    quote bind_quoted: [index_name: Keyword.fetch!(opts, :index_name)] do
      setup do
        {:ok, _} = Mora.OpenSearch.put("/#{unquote(index_name)}")

        on_exit(fn ->
          Mora.OpenSearch.delete("/#{unquote(index_name)}")
        end)

        :ok
      end
    end
  end
end
