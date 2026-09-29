defmodule Mora.Recall.OpensearchSearcherTest do
  use ExUnit.Case, async: true

  alias Mora.Recall.OpensearchSearcher

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"

  @sort [%{"_score" => "desc"}, %{"ad_ad_id" => "asc"}]

  defp base_must do
    [
      %{"term" => %{"status" => "active"}},
      %{"term" => %{"adp_id" => "adp1"}},
      %{"term" => %{"objective" => "reach and frequency"}}
    ]
  end

  test "always sorts stably, so search_after paging cannot duplicate or drop hits" do
    q = OpensearchSearcher.build_final_query("adp1", "reach and frequency", [], [], 80, nil)

    assert q["sort"] == @sort
    assert q["track_total_hits"] == false
    assert q["size"] == 80
  end

  test "omits from/offset paging entirely" do
    q = OpensearchSearcher.build_final_query("adp1", "reach and frequency", [], [], 80, nil)

    refute Map.has_key?(q, "from")
  end

  test "adds search_after only when a cursor is given" do
    q = OpensearchSearcher.build_final_query("adp1", "reach", [], [], 80, nil)
    refute Map.has_key?(q, "search_after")

    q = OpensearchSearcher.build_final_query("adp1", "reach", [], [], 80, [1.5, @id1])
    assert q["search_after"] == [1.5, @id1]
  end

  test "builds the mandatory clauses" do
    q = OpensearchSearcher.build_final_query("adp1", "reach and frequency", [], [], 80, nil)

    assert q == %{
             "query" => %{"bool" => %{"must" => base_must()}},
             "sort" => @sort,
             "size" => 80,
             "track_total_hits" => false
           }
  end

  test "ORs the requested slots rather than requiring all of them" do
    q =
      OpensearchSearcher.build_final_query(
        "adp1",
        "reach and frequency",
        [],
        [@id1, @id2],
        80,
        nil
      )

    assert q["query"]["bool"]["must"] ==
             base_must() ++
               [
                 %{
                   "bool" => %{
                     "should" => [
                       %{"term" => %{"slots" => @id1}},
                       %{"term" => %{"slots" => @id2}}
                     ],
                     "minimum_should_match" => 1
                   }
                 }
               ]
  end

  test "a single slot still produces a should clause" do
    q = OpensearchSearcher.build_final_query("adp1", "reach", [], [@id1], 80, nil)

    assert [%{"bool" => %{"should" => should, "minimum_should_match" => 1}}] =
             Enum.drop(q["query"]["bool"]["must"], 3)

    assert should == [%{"term" => %{"slots" => @id1}}]
  end

  test "appends the caller's query clauses after the mandatory ones" do
    custom = %{
      "bool" => %{
        "must" => [
          %{"match" => %{"keyword" => "washer"}},
          %{"range" => %{"year" => %{"gte" => 1900, "lte" => 1950}}}
        ]
      }
    }

    q =
      OpensearchSearcher.build_final_query("adp1", "conversion", [custom], [@id1, @id2], 80, nil)

    assert q["query"]["bool"]["must"] == [
             %{"term" => %{"status" => "active"}},
             %{"term" => %{"adp_id" => "adp1"}},
             %{"term" => %{"objective" => "conversion"}},
             %{
               "bool" => %{
                 "should" => [
                   %{"term" => %{"slots" => @id1}},
                   %{"term" => %{"slots" => @id2}}
                 ],
                 "minimum_should_match" => 1
               }
             },
             custom
           ]
  end

  test "a single (non-list) query clause is wrapped in a list" do
    custom = %{"term" => %{"categories" => "electronics"}}

    q = OpensearchSearcher.build_final_query("adp1", "reach", custom, [], 80, nil)

    assert List.last(q["query"]["bool"]["must"]) == custom
  end

  describe "next_cursor/1" do
    test "is nil for an empty page" do
      assert OpensearchSearcher.next_cursor([]) == nil
      assert OpensearchSearcher.next_cursor(nil) == nil
    end

    test "is the score and id of the last hit" do
      hits = [
        %{id: "a", score: 2.0},
        %{id: "b", score: 1.0}
      ]

      assert OpensearchSearcher.next_cursor(hits) == [1.0, "b"]
    end
  end
end
