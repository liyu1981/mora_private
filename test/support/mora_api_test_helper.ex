defmodule Mora.APITestHelper do
  defmacro __using__(opts) do
    quote bind_quoted: [token: Keyword.get(opts, :token, "just_for_test")] do
      setup %{conn: conn} do
        conn = put_req_header(conn, "authorization", "Bearer #{unquote(token)}")
        {:ok, conn: conn}
      end
    end
  end
end
