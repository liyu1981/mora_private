defmodule MoraApi.Plugs.Auth do
  import Plug.Conn

  alias Mora.Tracking
  alias MoraApi.Common.ApiToken

  def init(opts), do: opts

  def call(conn, _opts) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token] ->
        case ApiToken.validate_token(token) do
          {:ok, %{"adp_id" => adp_id, "source_id" => source_id} = claims} ->
            conn
            |> assign(:bearer_token, token)
            |> assign(:mora_adp_id, adp_id)
            |> assign(:mora_source_id, source_id)
            # the scope claim gates the manager routes; a token without one is
            # serve-only (see MoraApi.Common.ApiToken.granted_scopes/1)
            |> assign(:mora_scopes, ApiToken.granted_scopes(claims))

          {:error, reason} ->
            conn
            |> send_resp(401, "Unauthorized: #{inspect(reason)}")
            |> halt()
        end

      _ ->
        # A tracking pixel is fired from an <img src>, so it cannot carry an
        # Authorization header. Those requests authenticate with the HMAC signature
        # that Mora.Render puts in every tracking URL instead.
        case signed_request(conn) do
          {:ok, adp_id, source_id} ->
            conn
            |> assign(:mora_adp_id, adp_id)
            |> assign(:mora_source_id, source_id)

          :error ->
            conn
            |> send_resp(401, "Unauthorized")
            |> halt()
        end
    end
  end

  # Accepts `?adp_id=..&source_id=..&target_id=..&type=..&timestamp=..&sig=..`
  defp signed_request(conn) do
    params = conn.query_params

    with sig when is_binary(sig) <- params["sig"],
         adp_id when is_binary(adp_id) <- params["adp_id"],
         source_id when is_binary(source_id) <- params["source_id"],
         true <- Tracking.verify(params, sig) do
      {:ok, adp_id, source_id}
    else
      _ -> :error
    end
  end
end
