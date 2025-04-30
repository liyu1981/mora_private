defmodule MoraApi.Common.ApiToken do
  alias JSON.DecodeError

  def validate_token(token) do
    bin =
      token
      |> Base.url_decode64!(padding: false)
      |> Mora.Vault.decrypt!()
      |> :zlib.gunzip()

    decoded_obj =
      case CBOR.decode(bin) do
        {:ok, obj, _} -> obj
        _ -> raise DecodeError
      end

    case decoded_obj do
      %{"adp_id" => _, "source_id" => _, "type" => _} ->
        {:ok, decoded_obj}

      _ ->
        raise DecodeError
    end
  rescue
    _ ->
      {:error, "invalid token: #{token}"}
  end

  def build_dev_token(opts) do
    build_token(opts |> Map.merge(%{type: "dev"}))
  end

  def build_test_token(opts) do
    build_token(opts |> Map.merge(%{type: "test"}))
  end

  def build_token(opts) do
    opts
    |> CBOR.encode()
    |> :zlib.gzip()
    |> Mora.Vault.encrypt!()
    |> Base.url_encode64(padding: false)
  end
end
