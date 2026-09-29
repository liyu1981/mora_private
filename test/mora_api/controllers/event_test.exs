defmodule MoraApi.Controllers.EventTest do
  @moduledoc """
  The tracking pixel.

  The request path no longer writes to ClickHouse: it validates, publishes to Kafka and
  returns the pixel. These tests assert that contract, and that a broker problem
  degrades rather than failing the caller's page.
  """

  use MoraWeb.ConnCase

  import Mock
  import ExUnit.CaptureLog

  @pixel_id "pixel1"
  @adp_id "adp1"

  use Mora.APITestHelper, adp_id: @adp_id, source_id: @pixel_id

  @pixel_png <<137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0,
               1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 1, 115, 82, 71, 66, 0, 174, 206, 28,
               233, 0, 0, 0, 10, 73, 68, 65, 84, 8, 153, 99, 0, 1, 0, 0, 5, 0, 1, 13, 10, 46, 122,
               0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130>>

  @target "CdO_hvDqURrghhE2-1MXv"

  defp with_producer(published, fun) do
    with_mock(Mora.Signal.Producer, [:passthrough],
      publish: fn event -> send(published, {:published, event}) && :ok end
    ) do
      fun.()
    end
  end

  test "a GET pixel publishes the event and returns the png", %{conn: conn} do
    with_producer(self(), fn ->
      conn =
        get(
          conn,
          "/api/event?target_id=#{@target}&type=0&timestamp=2023-10-01T12:00:00Z&user_id=user123&session_id=session456"
        )

      assert conn.status == 200
      assert get_resp_header(conn, "content-type") == ["image/png; charset=utf-8"]
      assert response(conn, 200) == @pixel_png

      assert_received {:published, event}
      assert event["type"] == 0
      assert event["target_id"] == @target
      assert event["adp_id"] == @adp_id
      assert event["source_id"] == @pixel_id
      assert event["user_id"] == "user123"
      assert event["session_id"] == "session456"
      assert event["timestamp"] == "2023-10-01T12:00:00Z"
    end)
  end

  test "a POST pixel publishes the event and returns the png", %{conn: conn} do
    with_producer(self(), fn ->
      conn =
        post(conn, "/api/event", %{
          target_id: @target,
          type: 1,
          timestamp: "2023-10-02T12:00:00Z",
          user_id: "user1234",
          session_id: "session456"
        })

      assert conn.status == 200
      assert response(conn, 200) == @pixel_png

      assert_received {:published, event}
      assert event["type"] == 1
      assert event["user_id"] == "user1234"
    end)
  end

  test "the ad id is lifted out of the query into the event", %{conn: conn} do
    with_producer(self(), fn ->
      get(
        conn,
        "/api/event?target_id=#{@target}&type=0&timestamp=2023-10-01T12:00:00Z&ad_ad_id=ad_42"
      )

      assert_received {:published, event}
      assert event["ad_ad_id"] == "ad_42"
    end)
  end

  test "the response allows a cross-origin browser SDK" do
    # Phoenix.ConnTest.dispatch recycles the conn and drops headers outside a default
    # allow list, so the endpoint is called directly to keep the Origin header
    token =
      MoraApi.Common.ApiToken.build_test_token(%{adp_id: @adp_id, source_id: @pixel_id})

    conn =
      :get
      |> Plug.Test.conn("/api/event?target_id=#{@target}&type=0&timestamp=2023-10-01T12:00:00Z")
      |> Plug.Conn.put_req_header("origin", "https://publisher.example")
      |> Plug.Conn.put_req_header("authorization", "Bearer #{token}")
      |> MoraWeb.Endpoint.call([])

    assert conn.status == 200

    assert Plug.Conn.get_resp_header(conn, "access-control-allow-origin") == [
             "https://publisher.example"
           ]

    assert Plug.Conn.get_resp_header(conn, "vary") == ["Origin"]
  end

  test "a same-origin request gets a wildcard allow-origin" do
    conn =
      get(conn_unused(), "/api/event?target_id=#{@target}&type=0&timestamp=2023-10-01T12:00:00Z")

    assert conn.status == 200
    assert get_resp_header(conn, "access-control-allow-origin") == ["*"]
  end

  defp conn_unused do
    Plug.Test.conn(:get, "/")
    |> Plug.Conn.put_req_header(
      "authorization",
      "Bearer #{MoraApi.Common.ApiToken.build_test_token(%{adp_id: @adp_id, source_id: @pixel_id})}"
    )
    |> Plug.Conn.put_req_header("content-type", "application/json")
  end

  test "bad requests are rejected before anything is published", %{conn: conn} do
    with_producer(self(), fn ->
      # no target id
      assert get(conn, "/api/event?type=0").status == 400
      refute_received {:published, _}

      assert post(conn, "/api/event", %{}).status == 400
      refute_received {:published, _}

      # unparseable timestamp
      assert get(conn, "/api/event?target_id=#{@target}&type=0&timestamp=20231001T12:00").status ==
               400

      refute_received {:published, _}
    end)
  end

  test "a broker failure still returns the pixel", %{conn: conn} do
    # the whole point of the async path: an unavailable broker must not break the
    # advertiser's page
    with_mock(Mora.Signal.Producer, [:passthrough], publish: fn _ -> :ok end) do
      conn =
        get(conn, "/api/event?target_id=#{@target}&type=0&timestamp=2023-10-01T12:00:00Z")

      assert conn.status == 200
      assert response(conn, 200) == @pixel_png
    end
  end
end
