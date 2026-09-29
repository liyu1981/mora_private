defmodule Mora.Recall.GeneralSearcherTest do
  use ExUnit.Case
  alias Mora.Recall.GeneralAdsIndex
  alias Mora.Recall.GeneralSearcher

  import Mock
  import ExUnit.CaptureLog

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"
  @id3 "nyJIJs-CIxNB5YE5jaXKZ"

  def results_to_id_list_helper(results) do
    MapSet.to_list(MapSet.new(Enum.map(results, fn %{id: id} -> id end)))
  end

  defp page(hits) do
    {:ok, %Snap.SearchResponse{hits: %Snap.Hits{hits: hits}}}
  end

  defp hit(id, score), do: %{id: id, score: score}

  test "a short first page is returned as-is" do
    with_mocks [
      {Mora.Recall.RuntimeParams, [:passthrough],
       get_recall_batch_size!: fn -> 80 end, get_recall_max_results: fn -> 100 end},
      {Snap.Search, [:passthrough],
       search: fn _, _, _ -> page([hit(@id1, 1.0), hit(@id2, 0.5)]) end}
    ] do
      r = GeneralSearcher.search_ads("adp1", "reach", [], [])
      assert MapSet.new([@id1, @id2]) == MapSet.new(results_to_id_list_helper(r))
    end
  end

  test "full pages are followed via search_after until a short page" do
    with_mocks [
      {Mora.Recall.RuntimeParams, [:passthrough],
       get_recall_batch_size!: fn -> 2 end, get_recall_max_results: fn -> 100 end},
      {Snap.Search, [:passthrough],
       search: fn _, _, query ->
         case Map.get(query, "search_after") do
           nil ->
             page([hit(@id1, 2.0), hit(@id2, 1.0)])

           [1.0, @id2] ->
             page([hit(@id3, 0.5)])
         end
       end}
    ] do
      r = GeneralSearcher.search_ads("adp1", "reach", [], [])

      assert MapSet.new([@id1, @id2, @id3]) == MapSet.new(results_to_id_list_helper(r))
    end
  end

  test "the result cap bounds how many candidates one request recalls" do
    with_mocks [
      {Mora.Recall.RuntimeParams, [:passthrough],
       get_recall_batch_size!: fn -> 2 end, get_recall_max_results: fn -> 2 end},
      {Snap.Search, [:passthrough],
       search: fn _, _, _ -> page([hit("x1", 3.0), hit("x2", 2.0)]) end}
    ] do
      r = GeneralSearcher.search_ads("adp1", "reach", [], [])
      assert length(r) == 2
    end
  end

  test "an empty page ends the walk" do
    with_mocks [
      {Mora.Recall.RuntimeParams, [:passthrough],
       get_recall_batch_size!: fn -> 1 end, get_recall_max_results: fn -> 100 end},
      {Snap.Search, [:passthrough],
       search: fn _, _, query ->
         case Map.get(query, "search_after") do
           nil -> page([hit(@id1, 1.0)])
           _ -> page([])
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
      {Mora.Recall.RuntimeParams, [:passthrough],
       get_recall_batch_size!: fn -> 80 end, get_recall_max_results: fn -> 100 end}
    ] do
      log =
        capture_log(fn ->
          assert [] = GeneralSearcher.search_ads("adp1", "reach", [], [])
        end)

      assert log =~ "Failed to search ads:"
    end
  end

  test "a missing recall batch size degrades to no ads rather than crashing" do
    # no RuntimeParams mock: reads real Redis, where the key is not set
    log =
      capture_log(fn ->
        assert [] = GeneralSearcher.search_ads("adp1", "reach", [], [])
      end)

    assert log =~ "Failed to get recall page size"
  end

  test "opensearch data case" do
    test_ads_index = "recall_general_searcher_test"

    setup_opensearch_data = fn ->
      Mora.OpenSearch.delete("/#{test_ads_index}")
      {:ok, _} = Mora.OpenSearch.put("/#{test_ads_index}")

      {:ok, _} =
        Mora.OpenSearch.put(
          "/#{test_ads_index}/_mapping",
          GeneralAdsIndex.mappings()
        )

      for {id, attrs} <- [
            {"ad1", %{"objective" => "reach", "slots" => ["slot1"], "status" => "active"}},
            {"ad2", %{"objective" => "reach", "slots" => ["slot2"], "status" => "active"}},
            {"ad3", %{"objective" => "conversion", "slots" => ["slot1"], "status" => "active"}},
            {"ad4", %{"objective" => "conversion", "slots" => ["slot1"], "status" => "inactive"}}
          ] do
        doc =
          attrs
          |> Map.put("ad_ad_id", id)
          |> Map.put("adp_id", "adp1")
          |> Map.put("ad_campaign_id", "c_#{id}")

        {:ok, _} =
          Mora.OpenSearch.put("/#{test_ads_index}/_doc/#{id}?refresh=true", doc)
      end

      :ok
    end

    cleanup_opensearch_data = fn ->
      Mora.OpenSearch.delete("/#{test_ads_index}")
    end

    with_mocks [
      {Mora.Recall.GeneralAdsIndex, [:passthrough], index_name: fn -> test_ads_index end},
      {Mora.Recall.RuntimeParams, [:passthrough],
       get_recall_batch_size!: fn -> 2 end, get_recall_max_results: fn -> 100 end}
    ] do
      :ok = setup_opensearch_data.()

      results = GeneralSearcher.search_ads("adp1", "reach", [], [])
      assert ["ad1", "ad2"] == Enum.sort(results_to_id_list_helper(results))

      results = GeneralSearcher.search_ads("adp1", "conversion", [], [])
      assert ["ad3"] == results_to_id_list_helper(results)

      # slots are OR-ed: asking for slot2 returns the slot2 ad
      results = GeneralSearcher.search_ads("adp1", "reach", [], ["slot2"])
      assert ["ad2"] == results_to_id_list_helper(results)

      # ...and asking for both slots returns both ads, which the old AND-per-slot
      # query could not do
      results = GeneralSearcher.search_ads("adp1", "reach", [], ["slot1", "slot2"])
      assert ["ad1", "ad2"] == Enum.sort(results_to_id_list_helper(results))

      results =
        GeneralSearcher.search_ads(
          "adp1",
          "reach",
          [%{"term" => %{"ad_campaign_id" => "c_ad2"}}],
          []
        )

      assert ["ad2"] = results_to_id_list_helper(results)

      cleanup_opensearch_data.()
    end
  end
end
