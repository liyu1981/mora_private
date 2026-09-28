defmodule Mora.OpenSearch do
  use Snap.Cluster, otp_app: :mora

  defmodule GeneralAdsIndex do
    def index_name, do: "mora_general_ads_index"

    def mappings do
      # the doc _id will be ad_ad_id
      #
      # `keywords` / `categories` back the two recall query types in
      # Mora.Recall.QueryBuilder (a `match` on keywords, a `term` on categories), so
      # they must be mapped here or those queries can never match anything.
      #
      # The object fields are carried for Mora.Recall.AudienceFilter and
      # Mora.Bidding.Planner, which read them in Elixir from `_source` — they are
      # never used as OpenSearch filters. `enabled: false` keeps them in `_source`
      # without dynamic-mapping them, which is what made mixed-shaped documents
      # conflict (e.g. "mapper [audience_target.and] cannot be changed from long to
      # text"). `dynamic: false` is a safety net for any field added later.
      %{
        dynamic: false,
        properties: %{
          # the document _id; also the tiebreaker for the recall sort, so it must be a
          # mapped (indexed) keyword rather than only living in _source
          ad_ad_id: %{type: "keyword"},
          adp_id: %{type: "keyword"},
          ad_campaign_id: %{type: "keyword"},
          ad_creative_id: %{type: "keyword"},
          # objective is inherited from AdCampaign
          objective: %{type: "keyword"},
          # slots will be a list of slot ids, it may be calculated from placement
          slots: %{type: "keyword"},
          # this will be the combined status: campaign/ad
          status: %{type: "keyword"},
          # recall terms
          keywords: %{type: "text"},
          categories: %{type: "keyword"},
          # placement is inherited from AdCampaign
          placement: %{type: "object", enabled: false},
          # audience_target is inherited from AdCampaign
          audience_target: %{type: "object", enabled: false},
          landing_spec: %{type: "object", enabled: false},
          # creative_spec is rendered into the ad response
          creative_spec: %{type: "object", enabled: false},
          # bidding drives Mora.Bidding.Planner: either a fixed bid
          # (cpm/cpc/cpa) or a paced bid (budget + time_range + cost_bias)
          bidding: %{type: "object", enabled: false}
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
