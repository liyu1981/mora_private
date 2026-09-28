defmodule MoraApi.Controllers.AdServeTest do
  use MoraApi.ConnCase

  @adp_id "adp1"

  use Mora.APITestHelper, adp_id: @adp_id, source_id: "auction_api_test"
  use Mora.RuntimeParamsHelper
  use Mora.IdempotencyHelper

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

    # decode rather than compare the raw string: key order inside the error payload
    # is not part of the contract
    assert Jason.decode!(response(conn, 400)) == %{
             "error" => %{
               "path" => ["auction_type"],
               "reason" => "invalid_enum",
               "value" => "not_gsp"
             }
           }
  end

  test "an identical retry replays the original response instead of re-auctioning", %{
    conn: conn
  } do
    body = %{
      objective: "reach",
      recall: %{type: "keyword", expr: "iphone"},
      slots: ["slots1"],
      user_id: "user_retry",
      session_id: "session_retry"
    }

    with_mock(Snap.Search, [:passthrough],
      search: fn _, _, _ ->
        {:ok, %Snap.SearchResponse{hits: %Snap.Hits{hits: []}}}
      end
    ) do
      first_conn = post(conn, "/api/ad_serve", body)
      first = json_response(first_conn, 200)

      second_conn = post(conn, "/api/ad_serve", body)
      second = json_response(second_conn, 200)

      # the same request_id comes back, i.e. the stored answer was replayed
      assert first == second

      # and the caller is told it was a replay
      assert get_resp_header(second_conn, "x-mora-idempotent-replay") == ["true"]
    end
  end

  test "a different request is served independently", %{conn: conn} do
    with_mock(Snap.Search, [:passthrough],
      search: fn _, _, _ ->
        {:ok, %Snap.SearchResponse{hits: %Snap.Hits{hits: []}}}
      end
    ) do
      base = %{
        objective: "reach",
        recall: %{type: "keyword", expr: "iphone"},
        slots: ["slots1"],
        user_id: "user_diff",
        session_id: "session_diff"
      }

      a = conn |> post("/api/ad_serve", base) |> json_response(200)

      b =
        conn
        |> post("/api/ad_serve", Map.put(base, :user_id, "other_user"))
        |> json_response(200)

      # different users are different requests, so each gets its own auction
      assert a["request_id"] != b["request_id"]
    end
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

          # the response is a renderable ad response, not the internal pipeline
          assert robj["ads"] == []
          assert is_binary(robj["request_id"])
          assert robj["currency"] == "USD"

          # nothing internal leaks out
          refute Map.has_key?(robj, "ads_recalled")
          refute Map.has_key?(robj, "ads_biddings")
          refute Map.has_key?(robj, "recall_query")
          refute Map.has_key?(robj, "auction_results")
        end)

      assert log =~ "no such index [index_not_exist]"
    end
  end
end
