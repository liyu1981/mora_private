defmodule Mora.Recall.OpensearchSearcherTest do
  use ExUnit.Case
  alias Mora.Recall.OpensearchSearcher

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"

  test "build_final_query" do
    q = OpensearchSearcher.build_final_query("adp1", "reach and frequency", [], [], 80, 0)

    assert q == %{
             "query" => %{
               "bool" => %{
                 "must" => [
                   %{"term" => %{"status" => "active"}},
                   %{"term" => %{"adp_id" => "adp1"}},
                   %{"term" => %{"objective" => "reach and frequency"}}
                 ]
               }
             },
             "from" => 0,
             "size" => 80
           }

    q = OpensearchSearcher.build_final_query("adp1", "reach and frequency", [], [], 40, 10)

    assert q == %{
             "query" => %{
               "bool" => %{
                 "must" => [
                   %{"term" => %{"status" => "active"}},
                   %{"term" => %{"adp_id" => "adp1"}},
                   %{"term" => %{"objective" => "reach and frequency"}}
                 ]
               }
             },
             "from" => 10,
             "size" => 40
           }

    q =
      OpensearchSearcher.build_final_query("adp1", "reach and frequency", [], [@id1, @id2], 80, 0)

    assert q == %{
             "query" => %{
               "bool" => %{
                 "must" => [
                   %{"term" => %{"status" => "active"}},
                   %{"term" => %{"adp_id" => "adp1"}},
                   %{"term" => %{"objective" => "reach and frequency"}},
                   %{"term" => %{"slots" => @id1}},
                   %{"term" => %{"slots" => @id2}}
                 ]
               }
             },
             "from" => 0,
             "size" => 80
           }

    q =
      OpensearchSearcher.build_final_query(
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
        [@id1, @id2],
        80,
        0
      )

    assert q == %{
             "query" => %{
               "bool" => %{
                 "must" => [
                   %{"term" => %{"status" => "active"}},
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
             },
             "from" => 0,
             "size" => 80
           }
  end
end
