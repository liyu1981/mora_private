defmodule Mora.OpenSearch do
  use Snap.Cluster, otp_app: :mora

  def general_ads_index, do: "general_ads"

  def ensure_general_ads_index do
    index_path = "/#{general_ads_index()}"

    case Mora.OpenSearch.get(index_path) do
      {:ok, _} ->
        :ok

      _ ->
        case Mora.OpenSearch.put(index_path) do
          {:ok, _} ->
            :ok

          {_, response} ->
            raise RuntimeError,
                  "Failed to create OpenSearch index #{general_ads_index()}: #{inspect(response)}"
        end
    end
  end
end
