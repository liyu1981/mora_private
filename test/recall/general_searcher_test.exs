defmodule Mora.Recall.GeneralSearcherTest do
  use ExUnit.Case
  alias Mora.Recall.GeneralSearcher

  import Mock
  import ExUnit.CaptureLog

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"

  def results_to_id_list_helper(results) do
    MapSet.to_list(MapSet.new(Enum.map(results, fn %{id: id} -> id end)))
  end

  test "mock data cases" do
    with_mocks [
      {Mora.Recall.RuntimeParams, [:passthrough], get_recall_batch_size!: fn -> 2 end},
      {Snap.Search, [:passthrough],
       search: fn _, _, _ ->
         {:ok,
          %Snap.SearchResponse{
            hits: %Snap.Hits{
              hits: [
                %{id: @id1},
                %{id: @id2}
              ]
            }
          }}
       end},
      {Mora.Repo, [:passthrough], all: fn _ -> [@id1, @id2] end}
    ] do
      r = GeneralSearcher.search_ads("adp1", "reach", [], [])
      assert MapSet.new([@id1, @id2]) == MapSet.new(results_to_id_list_helper(r))
    end

    with_mocks [
      {Mora.Recall.RuntimeParams, [:passthrough], get_recall_batch_size!: fn -> 2 end},
      {Snap.Search, [:passthrough],
       search: fn _, _, %{"from" => from} ->
         case from do
           0 ->
             {:ok,
              %Snap.SearchResponse{
                hits: %Snap.Hits{
                  hits: [
                    %{id: @id1}
                  ]
                }
              }}

           1 ->
             {:ok,
              %Snap.SearchResponse{
                hits: %Snap.Hits{
                  hits: [
                    %{id: @id2}
                  ]
                }
              }}
         end
       end}
    ] do
      r = GeneralSearcher.search_ads("adp1", "reach", [], [])

      assert MapSet.new([@id1, @id2]) ==
               MapSet.new(results_to_id_list_helper(r))
    end

    with_mocks [
      {Mora.Recall.RuntimeParams, [:passthrough], get_recall_batch_size!: fn -> 2 end},
      {Snap.Search, [:passthrough],
       search: fn _, _, %{"from" => from} ->
         case from do
           0 ->
             {:ok,
              %Snap.SearchResponse{
                hits: %Snap.Hits{
                  hits: [
                    %{id: @id1}
                  ]
                }
              }}

           1 ->
             {:ok,
              %Snap.SearchResponse{
                hits: %Snap.Hits{
                  hits: []
                }
              }}
         end
       end}
    ] do
      r = GeneralSearcher.search_ads("adp1", "reach", [], [])
      assert MapSet.new([@id1]) == MapSet.new(results_to_id_list_helper(r))
    end
  end

  test "edge cases" do
    with_mocks [
      {Snap.Search, [:passthrough], search: fn _, _, _ -> {:error, "unknown reason"} end},
      {Mora.Repo, [:passthrough], all: fn _ -> [] end},
      {Mora.Recall.RuntimeParams, [:passthrough], get_recall_batch_size!: fn -> 80 end}
    ] do
      log =
        capture_log(fn ->
          assert [] = GeneralSearcher.search_ads("adp1", "reach", [], [])
        end)

      assert log =~ "Failed to search ads:"
    end
  end

  test "opensearch data case" do
    test_ads_index = "recall_general_searcher_test"

    setup_opensearch_data = fn ->
      Mora.OpenSearch.delete("/#{test_ads_index}")
      {:ok, _} = Mora.OpenSearch.put("/#{test_ads_index}")

      {:ok, _} =
        Mora.OpenSearch.put(
          "/#{test_ads_index}/_mapping",
          Mora.OpenSearch.GeneralAdsIndex.mappings()
        )

      {:ok, _} =
        Mora.OpenSearch.put("/#{test_ads_index}/_doc/ad1?refresh=true", %{
          "adp_id" => "adp1",
          "ad_campaign_id" => "c1",
          "objective" => "reach",
          "slots" => ["slot1"],
          "status" => "active"
        })

      {:ok, _} =
        Mora.OpenSearch.put("/#{test_ads_index}/_doc/ad2?refresh=true", %{
          "adp_id" => "adp1",
          "ad_campaign_id" => "c2",
          "objective" => "reach",
          "slots" => ["slot2"],
          "status" => "active"
        })

      {:ok, _} =
        Mora.OpenSearch.put("/#{test_ads_index}/_doc/ad3?refresh=true", %{
          "adp_id" => "adp1",
          "ad_campaign_id" => "c3",
          "objective" => "conversion",
          "slots" => ["slot1"],
          "status" => "active"
        })

      {:ok, _} =
        Mora.OpenSearch.put("/#{test_ads_index}/_doc/ad4?refresh=true", %{
          "adp_id" => "adp1",
          "ad_campaign_id" => "c4",
          "objective" => "conversion",
          "slots" => ["slot1"],
          "status" => "inactive"
        })

      :ok
    end

    cleanup_opensearch_data = fn ->
      Mora.OpenSearch.delete("/#{test_ads_index}")
    end

    with_mocks [
      {Mora.OpenSearch.GeneralAdsIndex, [:passthrough], index_name: fn -> test_ads_index end},
      {Mora.Recall.RuntimeParams, [:passthrough], get_recall_batch_size!: fn -> 2 end}
    ] do
      :ok = setup_opensearch_data.()

      results = GeneralSearcher.search_ads("adp1", "reach", [], [])
      assert ["ad1", "ad2"] == results_to_id_list_helper(results)

      results = GeneralSearcher.search_ads("adp1", "conversion", [], [])
      assert ["ad3"] == results_to_id_list_helper(results)

      results = GeneralSearcher.search_ads("adp1", "reach", [], ["slot2"])
      assert ["ad2"] == results_to_id_list_helper(results)

      results =
        GeneralSearcher.search_ads(
          "adp1",
          "reach",
          [%{"term" => %{"ad_campaign_id" => "c2"}}],
          []
        )

      assert ["ad2"] = results_to_id_list_helper(results)

      cleanup_opensearch_data.()
    end
  end
end
