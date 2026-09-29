defmodule Mora.Tracking do
  @moduledoc """
  Signs and verifies tracking URLs.

  A tracking pixel is fired from an `<img src>` (or a browser `fetch`), so it cannot
  carry an `Authorization` header, and putting the tenant's API token in the URL would
  leak it into logs and referrers. Instead each tracking URL carries the publisher
  identity plus an HMAC-SHA256 signature over the signed fields, which the event
  endpoint verifies before accepting the event.
  """

  # ad_ad_id is signed so a caller cannot attribute an impression to another ad,
  # which would let it burn that advertiser's budget.
  @signed_fields ["adp_id", "source_id", "ad_ad_id", "target_id", "type", "timestamp"]

  @doc "The fields covered by the signature."
  @spec signed_fields() :: [String.t()]
  def signed_fields, do: @signed_fields

  @doc "The canonical string a signature is computed over (field order is fixed)."
  @spec canonical(map()) :: String.t()
  def canonical(params) do
    @signed_fields
    |> Enum.map_join("&", fn field -> "#{field}=#{params |> Map.get(field) |> to_param()}" end)
  end

  @doc "Computes the signature for `params`."
  @spec sign(map()) :: String.t()
  def sign(params) do
    :hmac
    |> :crypto.mac(:sha256, secret(), canonical(params))
    |> Base.url_encode64(padding: false)
  end

  @doc """
  Verifies `params` against `signature`.

  Uses a constant-time comparison so a signature cannot be recovered by timing.
  """
  @spec verify(map(), String.t() | nil) :: boolean()
  def verify(params, signature) when is_binary(signature) do
    expected = sign(params)

    byte_size(expected) == byte_size(signature) and
      Plug.Crypto.secure_compare(expected, signature)
  end

  def verify(_params, _signature), do: false

  @doc "The publisher fields carried in a tracking URL."
  @spec identity(map()) :: map()
  def identity(%{adp_id: adp_id, source_id: source_id}) when is_binary(source_id) do
    %{"adp_id" => adp_id, "source_id" => source_id}
  end

  def identity(_params), do: %{}

  defp to_param(nil), do: ""
  defp to_param(value), do: to_string(value)

  defp secret do
    case Application.get_env(:mora, :tracking_secret) do
      nil -> raise "Mora.Tracking secret is not configured (set :tracking_secret)"
      secret -> secret
    end
  end
end
