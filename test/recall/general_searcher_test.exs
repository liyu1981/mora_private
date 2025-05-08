defmodule Mora.Recall.GeneralSearcherTest do
  use ExUnit.Case
  alias Mora.Recall.GeneralSearcher

  import Mock
  import ExUnit.CaptureLog

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"

  test "normal cases" do
    with_mocks [
      {Mora.Recall.RuntimeParams, [:passthrough], get_recall_batch_size: fn -> {:ok, 2} end},
      {Snap.Search, [:passthrough],
       search: fn _, _, _ ->
         {:ok,
          %Snap.SearchResponse{
            hits: %Snap.Hits{
              hits: [
                %{"_id" => @id1},
                %{"_id" => @id2}
              ]
            }
          }}
       end},
      {Mora.Repo, [:passthrough], all: fn _ -> [@id1, @id2] end}
    ] do
      assert MapSet.new([@id1, @id2]) ==
               MapSet.new(
                 Enum.map(
                   GeneralSearcher.search_ads("adp1", "reach and frequency", [], []),
                   fn %{
                        "_id" => id
                      } ->
                     id
                   end
                 )
               )
    end

    with_mocks [
      {Mora.Recall.RuntimeParams, [:passthrough], get_recall_batch_size: fn -> {:ok, 2} end},
      {Snap.Search, [:passthrough],
       search: fn _, _, %{"from" => from} ->
         case from do
           0 ->
             {:ok,
              %Snap.SearchResponse{
                hits: %Snap.Hits{
                  hits: [
                    %{"_id" => @id1}
                  ]
                }
              }}

           1 ->
             {:ok,
              %Snap.SearchResponse{
                hits: %Snap.Hits{
                  hits: [
                    %{"_id" => @id2}
                  ]
                }
              }}
         end
       end},
      {Mora.Repo, [:passthrough], all: fn _ -> [@id1, @id2] end}
    ] do
      assert MapSet.new([@id1, @id2]) ==
               MapSet.new(
                 Enum.map(
                   GeneralSearcher.search_ads("adp1", "reach and frequency", [], []),
                   fn %{
                        "_id" => id
                      } ->
                     id
                   end
                 )
               )
    end

    with_mocks [
      {Mora.Recall.RuntimeParams, [:passthrough], get_recall_batch_size: fn -> {:ok, 2} end},
      {Snap.Search, [:passthrough],
       search: fn _, _, %{"from" => from} ->
         case from do
           0 ->
             {:ok,
              %Snap.SearchResponse{
                hits: %Snap.Hits{
                  hits: [
                    %{"_id" => @id1}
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
       end},
      {Mora.Repo, [:passthrough], all: fn _ -> [@id1] end}
    ] do
      r = GeneralSearcher.search_ads("adp1", "reach and frequency", [], [])
      assert length(r) == 1
      assert MapSet.new([@id1]) == MapSet.new(Enum.map(r, fn %{"_id" => id} -> id end))
    end
  end

  test "edge cases" do
    with_mocks [
      {Snap.Search, [:passthrough], search: fn _, _, _ -> :unknown end},
      {Mora.Repo, [:passthrough], all: fn _ -> [] end},
      {Mora.Recall.RuntimeParams, [:passthrough], get_recall_batch_size: fn -> {:ok, 80} end}
    ] do
      assert [] = GeneralSearcher.search_ads("adp1", "reach and frequency", [], [])
    end

    with_mocks [
      {Snap.Search, [:passthrough], search: fn _, _, _ -> {:error, "unknown reason"} end},
      {Mora.Repo, [:passthrough], all: fn _ -> [] end},
      {Mora.Recall.RuntimeParams, [:passthrough], get_recall_batch_size: fn -> {:ok, 80} end}
    ] do
      log =
        capture_log(fn ->
          assert [] = GeneralSearcher.search_ads("adp1", "reach and frequency", [], [])
        end)

      assert log =~ "Failed to search ads:"
    end
  end
end
