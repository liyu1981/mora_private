defmodule Mora.RecallTest do
  use ExUnit.Case
  alias Mora.Recall
  import Mock

  test "correctly insert recall_query" do
    with_mock(Recall.RecallImpl, [:passthrough], recall_ads_impl: fn pipeline -> pipeline end) do
      r = Recall.recall_ads(%{recall: %{type: "keyword", expr: ["iphone"]}})

      assert r.recall_query == %{
               "bool" => %{"must" => [%{"match" => %{"keywords" => "iphone"}}]}
             }

      r = Recall.recall_ads(%{recall: %{type: "category", expr: ["iphone"]}})

      assert r.recall_query == %{
               "bool" => %{"must" => [%{"term" => %{"categories" => "iphone"}}]}
             }

      r =
        Recall.recall_ads(%{
          recall: %{
            type: "custom_query",
            query: %{"bool" => %{"must" => [%{"match" => %{"keywords" => "iphone"}}]}}
          }
        })

      assert r.recall_query == %{
               "bool" => %{"must" => [%{"match" => %{"keywords" => "iphone"}}]}
             }
    end
  end
end
