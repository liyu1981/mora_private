defmodule Mora.APITestHelper do
  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      setup %{conn: conn} do
        token =
          cond do
            Keyword.has_key?(unquote(opts), :token) ->
              unquote(opts)[:token]

            Keyword.has_key?(unquote(opts), :adp_id) and
                Keyword.has_key?(unquote(opts), :source_id) ->
              if Keyword.has_key?(unquote(opts), :type) and
                   Keyword.get(unquote(opts), :type) == "dev" do
                MoraApi.Common.ApiToken.build_dev_token(%{
                  adp_id: unquote(opts)[:adp_id],
                  source_id: unquote(opts)[:source_id]
                })
              else
                MoraApi.Common.ApiToken.build_test_token(%{
                  adp_id: unquote(opts)[:adp_id],
                  source_id: unquote(opts)[:source_id]
                })
              end

            true ->
              MoraApi.Common.ApiToken.build_test_token(%{
                adp_id: "adp1",
                source_id: "pixel1"
              })
          end

        conn = put_req_header(conn, "authorization", "Bearer #{token}")
        {:ok, conn: conn}
      end
    end
  end
end
