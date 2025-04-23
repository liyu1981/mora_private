defmodule Mora.Recall.QueryBuilderTest do
  use ExUnit.Case

  alias Mora.Recall.QueryBuilder

  test "build_recall_query with keyword" do
    assert QueryBuilder.build_recall_query(:keyword, "iphone") == %{
             "bool" => %{"must" => [%{"match" => %{"keywords" => "iphone"}}]}
           }

    assert QueryBuilder.build_recall_query(:keyword, %{or: ["iphone", "android"]}) == %{
             "bool" => %{
               "must" => [
                 %{
                   "bool" => %{
                     "minimum_should_match" => 1,
                     "should" => [
                       %{"match" => %{"keywords" => "iphone"}},
                       %{"match" => %{"keywords" => "android"}}
                     ]
                   }
                 }
               ]
             }
           }

    assert QueryBuilder.build_recall_query(:keyword, %{
             or: ["iphone", %{and: ["android", "google"]}]
           }) ==
             %{
               "bool" => %{
                 "must" => [
                   %{
                     "bool" => %{
                       "minimum_should_match" => 1,
                       "should" => [
                         %{"match" => %{"keywords" => "iphone"}},
                         %{
                           "bool" => %{
                             "must" => [
                               %{"match" => %{"keywords" => "android"}},
                               %{"match" => %{"keywords" => "google"}}
                             ]
                           }
                         }
                       ]
                     }
                   }
                 ]
               }
             }

    assert QueryBuilder.build_recall_query(:keyword, %{not: "iphone"}) == %{
             "bool" => %{
               "must" => [
                 %{"bool" => %{"must_not" => [%{"match" => %{"keywords" => "iphone"}}]}}
               ]
             }
           }
  end

  test "build_recall_query with category" do
    assert QueryBuilder.build_recall_query(:category, "iphone") == %{
             "bool" => %{"must" => [%{"term" => %{"categories" => "iphone"}}]}
           }

    assert QueryBuilder.build_recall_query(:category, %{or: ["iphone", "android"]}) == %{
             "bool" => %{
               "must" => [
                 %{
                   "bool" => %{
                     "minimum_should_match" => 1,
                     "should" => [
                       %{"term" => %{"categories" => "iphone"}},
                       %{"term" => %{"categories" => "android"}}
                     ]
                   }
                 }
               ]
             }
           }

    assert QueryBuilder.build_recall_query(:category, %{
             or: ["iphone", %{and: ["android", "google"]}]
           }) ==
             %{
               "bool" => %{
                 "must" => [
                   %{
                     "bool" => %{
                       "minimum_should_match" => 1,
                       "should" => [
                         %{"term" => %{"categories" => "iphone"}},
                         %{
                           "bool" => %{
                             "must" => [
                               %{"term" => %{"categories" => "android"}},
                               %{"term" => %{"categories" => "google"}}
                             ]
                           }
                         }
                       ]
                     }
                   }
                 ]
               }
             }

    assert QueryBuilder.build_recall_query(:category, %{not: "iphone"}) == %{
             "bool" => %{
               "must" => [
                 %{"bool" => %{"must_not" => [%{"term" => %{"categories" => "iphone"}}]}}
               ]
             }
           }
  end

  test "build_recall_query with custom query" do
    q = %{
      "bool" => %{
        "must" => [
          %{"match" => %{"keyword" => "washer"}},
          %{"range" => %{"year" => %{"gte" => 1900, "lte" => 1950}}}
        ]
      }
    }

    assert QueryBuilder.build_recall_query(:custom_query, q) == q
  end
end
