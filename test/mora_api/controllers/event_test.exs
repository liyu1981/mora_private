defmodule MoraApi.Controllers.EventTest do
  use MoraWeb.ConnCase

  alias Mora.Signal.Cxr

  import Mock
  import ExUnit.CaptureLog

  use Mora.APITestHelper

  @pixel_png <<137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0,
               1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 1, 115, 82, 71, 66, 0, 174, 206, 28,
               233, 0, 0, 0, 10, 73, 68, 65, 84, 8, 153, 99, 0, 1, 0, 0, 5, 0, 1, 13, 10, 46, 122,
               0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130>>

  use Mora.ClickhouseTestHelper, table_name: "signal_cxr"

  @id1 "CgImZdncxoVV_oyt8HjDq"
  @id2 "CdO_hvDqURrghhE2-1MXv"

  test "normal GET/POST /api/events", %{conn: conn} do
    conn =
      get(
        conn,
        "/api/event?id=#{@id1}&target_id=#{@id2}&type=0&timestamp=2023-10-01T12:00:00Z&user_id=user123&session_id=session456&context=%7B%22key1%22%3A%22value1%22%2C%22key2%22%3A%22value2%22%7D"
      )

    assert get_resp_header(conn, "content-type") == ["image/png; charset=utf-8"]

    assert response(conn, 200) == @pixel_png

    events = Cxr.count_events(@id2)
    assert events == [{0, 1}]

    conn =
      post(conn, "/api/event", %{
        id: @id1,
        target_id: @id2,
        type: 1,
        timestamp: "2023-10-02T12:00:00Z",
        user_id: "user1234",
        session_id: "session456",
        context: %{}
      })

    assert get_resp_header(conn, "content-type") == ["image/png; charset=utf-8"]

    assert response(conn, 200) == @pixel_png

    events = Cxr.count_events(@id2)
    assert events == [{0, 1}, {1, 1}]
  end

  test "bad request GET/POST /api/events", %{conn: conn} do
    log =
      capture_log(fn ->
        conn = get(conn, "/api/event")
        assert conn.status == 400
      end)

    assert log =~ "Validation failed:"

    log =
      capture_log(fn ->
        conn = post(conn, "/api/event")
        assert conn.status == 400
      end)

    assert log =~ "Validation failed:"

    log =
      capture_log(fn ->
        conn =
          get(
            conn,
            "/api/event?id=#{@id1}&target_id=#{@id2}&type=0&timestamp=20231001T12:00&user_id=user123&session_id=session456&context=%7B%22key1%22%3A%22value1%22%2C%22key2%22%3A%22value2%22%7D"
          )

        assert conn.status == 400
      end)

    assert log =~ "Validation failed:"

    log =
      capture_log(fn ->
        conn =
          post(conn, "/api/event", %{
            timestamp: "20231002T12:00:00Z"
          })

        assert conn.status == 400
      end)

    assert log =~ "Validation failed:"

    with_mock(Mora.ChRepo, [:passthrough],
      insert: fn _changeset -> {:error, "for test db error"} end
    ) do
      log =
        capture_log(fn ->
          conn =
            get(
              conn,
              "/api/event?id=#{@id1}&target_id=#{@id2}&type=0&timestamp=2023-10-01T12:00:00Z&user_id=user123&session_id=session456&context=%7B%22key1%22%3A%22value1%22%2C%22key2%22%3A%22value2%22%7D"
            )

          assert conn.status == 500
        end)

      assert log =~ "[error] Database insert error: \"for test db error\""

      log =
        capture_log(fn ->
          conn =
            post(conn, "/api/event", %{
              id: @id1,
              target_id: @id2,
              type: 1,
              timestamp: "2023-10-02T12:00:00Z",
              user_id: "user1234",
              session_id: "session456",
              context: %{}
            })

          assert conn.status == 500
        end)

      assert log =~ "[error] Database insert error: \"for test db error\""
    end
  end
end
