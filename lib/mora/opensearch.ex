defmodule Mora.OpenSearch do
  use Snap.Cluster, otp_app: :mora

  defmodule GeneralAdsIndex do
    def index_name, do: "mora_general_ads_index"

    def mappings do
      # the doc _id will be ad_ad_id
      %{
        properties: %{
          adp_id: %{type: "keyword"},
          ad_campaign_id: %{type: "keyword"},
          # objective is inherited from AdCampaign
          objective: %{type: "keyword"},
          # slots will be a list of slot ids, it may be calculated from placement
          slots: %{type: "keyword"},
          # this will be the combined status: campaign/ad
          status: %{type: "keyword"},
          # placement is inherited from AdCampaign
          placement: %{type: "object", enabled: true},
          # audience_target is inherited from AdCampaign
          audience_target: %{type: "object", enabled: true},
          landing_spec: %{type: "object", enabled: true}
        }
      }
    end

    def ensure! do
      ensure_index!()
      ensure_index_mappings!()
      :ok
    end

    def ensure_index_mappings! do
      index_path = "/#{index_name()}/_mapping"

      case Mora.OpenSearch.put(index_path, mappings()) do
        {:ok, _} ->
          :ok

        {_, response} ->
          raise RuntimeError,
                "Failed to create OpenSearch index mappings for #{index_name()}: #{inspect(response)}"
      end
    end

    def ensure_index! do
      index_path = "/#{index_name()}"

      case Mora.OpenSearch.get(index_path) do
        {:ok, _} ->
          :ok

        _ ->
          case Mora.OpenSearch.put(index_path) do
            {:ok, _} ->
              :ok

            {_, response} ->
              raise RuntimeError,
                    "Failed to create OpenSearch index #{index_name()}: #{inspect(response)}"
          end
      end
    end
  end
end
