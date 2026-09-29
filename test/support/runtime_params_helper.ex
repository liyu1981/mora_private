defmodule Mora.RuntimeParamsHelper do
  alias Mora.Recall.RuntimeParams

  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      setup do
        RuntimeParams.set_recall_batch_size(unquote(opts)[:recall_batch_size] || 80)

        on_exit(fn ->
          Mora.Redix.del(RuntimeParams.key_recall_batch_size())
        end)

        :ok
      end
    end
  end
end
