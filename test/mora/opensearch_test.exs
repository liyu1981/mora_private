defmodule Mora.OpenSearchTest do
  use ExUnit.Case

  @test_index_name "test_index_os"

  use Mora.OpenSearchTestHelper, index_name: @test_index_name

  test "make sure opensearch works" do
    {:ok, r} = Mora.OpenSearch.get("/#{@test_index_name}")
    assert Map.has_key?(r, @test_index_name)

    {:ok, r} = Snap.Search.search(Mora.OpenSearch, @test_index_name, %{})
    assert Map.has_key?(r, :hits)

    {:ok, r} =
      Snap.Search.search(Mora.OpenSearch, @test_index_name, %{
        "query" => %{
          "bool" => %{
            "must" => [
              %{"term" => %{"adp_id" => "adp1"}},
              %{"term" => %{"objective" => "reach"}},
              %{"term" => %{"slots" => "slots1"}},
              %{"bool" => %{"must" => [%{"match" => %{"keywords" => "iphone"}}]}}
            ]
          }
        }
      })

    assert Map.has_key?(r, :hits)
  end
end
