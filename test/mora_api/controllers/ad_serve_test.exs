defmodule MoraApi.Controllers.AdServeTest do
  use MoraApi.ConnCase

  @adp_id "adp1"

  use Mora.APITestHelper, adp_id: @adp_id, source_id: "auction_api_test"
  use Mora.RuntimeParamsHelper

  import Mock
  import ExUnit.CaptureLog

  test "auction by all mock data", %{conn: conn} do
    with_mocks([
      {Snap.Search, [:passthrough],
       search: fn _, _, _ ->
         {:ok, %Snap.SearchResponse{hits: %Snap.Hits{hits: []}}}
       end},
      {Mora.Recall.AudienceFilter, [:passthrough], qualify_one: fn ad, _, _, _ -> ad end}
    ]) do
      log =
        capture_log(fn ->
          conn =
            conn
            |> post(
              "/api/ad_serve",
              %{
                # no auction type, should be the default value: "gsp"
                objective: "reach",
                recall: %{
                  type: "keyword",
                  expr: "iphone"
                },
                slots: ["slots1"],
                user_id: "user123",
                session_id: "session456"
              }
            )

          IO.puts(Jason.encode!(Jason.decode!(conn.resp_body), pretty: true))
        end)

      IO.puts(log)
    end
  end

  test "edge case: invalid auction type", %{conn: conn} do
    conn =
      conn
      |> post(
        "/api/ad_serve",
        %{
          auction_type: "not_gsp",
          objective: "reach",
          recall: %{
            type: "keyword",
            expr: "iphone"
          },
          slots: ["slots1"],
          user_id: "user123",
          session_id: "session456"
        }
      )

    assert response(conn, 400) ==
             "{\"error\":{\"path\":[\"auction_type\"],\"reason\":\"invalid_enum\",\"value\":\"not_gsp\"}}"
  end

  test "edge case: invalid general ads index", %{conn: conn} do
    with_mock(Mora.OpenSearch.GeneralAdsIndex, [:passthrough],
      index_name: fn -> "index_not_exist" end
    ) do
      log =
        capture_log(fn ->
          conn =
            conn
            |> put_req_header("content-type", "application/json")
            |> post(
              "/api/ad_serve",
              %{
                # no auction type, should be the default value: "gsp"
                objective: "reach",
                recall: %{
                  type: "keyword",
                  expr: "iphone"
                },
                slots: ["slots1"],
                user_id: "user123",
                session_id: "session456"
              }
            )

          robj = Jason.decode!(response(conn, 200))
          assert robj["ads_recalled"] == []
          assert robj["ads_biddings"] == []

          assert robj["recall_query"] == %{
                   "bool" => %{"must" => [%{"match" => %{"keywords" => "iphone"}}]}
                 }

          assert robj["auction_results"]["winning_bids"] == []
        end)

      assert log =~ "no such index [index_not_exist]"
    end
  end
end
