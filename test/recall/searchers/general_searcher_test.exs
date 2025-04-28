defmodule Mora.Recall.Searchers.GeneralSearcherTest do
  use ExUnit.Case
  alias Mora.Recall.Searchers.GeneralSearcher

  import Mock
  import ExUnit.CaptureLog

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"

  test "build_final_query" do
    q = GeneralSearcher.build_final_query("adp1", "reach and frequency", [], [])

    assert q == %{
             "query" => %{
               "bool" => %{
                 "must" => [
                   %{"term" => %{"adp_id" => "adp1"}},
                   %{"term" => %{"objective" => "reach and frequency"}}
                 ]
               }
             }
           }

    q = GeneralSearcher.build_final_query("adp1", "reach and frequency", [], [@id1, @id2])

    assert q == %{
             "query" => %{
               "bool" => %{
                 "must" => [
                   %{"term" => %{"adp_id" => "adp1"}},
                   %{"term" => %{"objective" => "reach and frequency"}},
                   %{"term" => %{"slots" => @id1}},
                   %{"term" => %{"slots" => @id2}}
                 ]
               }
             }
           }

    q =
      GeneralSearcher.build_final_query(
        "adp1",
        "conversion",
        [
          %{
            "bool" => %{
              "must" => [
                %{"match" => %{"keyword" => "washer"}},
                %{"range" => %{"year" => %{"gte" => 1900, "lte" => 1950}}}
              ]
            }
          }
        ],
        [@id1, @id2]
      )

    assert q == %{
             "query" => %{
               "bool" => %{
                 "must" => [
                   %{"term" => %{"adp_id" => "adp1"}},
                   %{"term" => %{"objective" => "conversion"}},
                   %{"term" => %{"slots" => @id1}},
                   %{"term" => %{"slots" => @id2}},
                   %{
                     "bool" => %{
                       "must" => [
                         %{"match" => %{"keyword" => "washer"}},
                         %{"range" => %{"year" => %{"gte" => 1900, "lte" => 1950}}}
                       ]
                     }
                   }
                 ]
               }
             }
           }
  end

  test "edge cases" do
    with_mock Snap.Search, [:passthrough], search: fn _, _, _ -> :unknown end do
      assert [] = GeneralSearcher.search_ads("adp1", "reach and frequency", [], [])
    end

    with_mock Snap.Search, [:passthrough], search: fn _, _, _ -> {:error, "unknown reason"} end do
      log =
        capture_log(fn ->
          assert [] = GeneralSearcher.search_ads("adp1", "reach and frequency", [], [])
        end)

      assert log =~ "Failed to search ads:"
    end
  end
end
