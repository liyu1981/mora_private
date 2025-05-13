defmodule Mora.RuntimeParamsHelper do
  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      setup do
        Mora.Recall.RuntimeParams.set_recall_batch_size(unquote(opts)[:recall_batch_size] || 80)

        on_exit(fn ->
          Mora.Redix.del(Mora.Recall.RuntimeParams.key_recall_batch_size())
        end)

        :ok
      end
    end
  end
end
