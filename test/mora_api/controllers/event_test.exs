defmodule MoraApi.Controllers.EventTest do
  use MoraWeb.ConnCase

  alias Mora.ChRepo
  alias Mora.ChRepo.SignalCxr

  import Mock
  import ExUnit.CaptureLog
  import Ecto.Query

  @pixel_id "pixel1"
  @adp_id "adp1"

  use Mora.APITestHelper, adp_id: @adp_id, source_id: @pixel_id

  @pixel_png <<137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0,
               1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 1, 115, 82, 71, 66, 0, 174, 206, 28,
               233, 0, 0, 0, 10, 73, 68, 65, 84, 8, 153, 99, 0, 1, 0, 0, 5, 0, 1, 13, 10, 46, 122,
               0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130>>

  use Mora.ClickhouseTestHelper, table_name: "signal_cxr"

  @id2 "CdO_hvDqURrghhE2-1MXv"

  test "normal GET/POST /api/events", %{conn: conn} do
    conn =
      get(
        conn,
        "/api/event?target_id=#{@id2}&type=0&timestamp=2023-10-01T12:00:00Z&user_id=user123&session_id=session456&context=%7B%22key1%22%3A%22value1%22%2C%22key2%22%3A%22value2%22%7D"
      )

    assert get_resp_header(conn, "content-type") == ["image/png; charset=utf-8"]

    assert response(conn, 200) == @pixel_png

    events = count_events(@adp_id, @id2)
    assert events == [{0, 1}]

    conn =
      post(
        conn,
        "/api/event",
        %{
          target_id: @id2,
          type: 1,
          timestamp: "2023-10-02T12:00:00Z",
          user_id: "user1234",
          session_id: "session456",
          context: %{}
        }
      )

    assert get_resp_header(conn, "content-type") == ["image/png; charset=utf-8"]

    assert response(conn, 200) == @pixel_png

    events = count_events(@adp_id, @id2)
    assert events == [{0, 1}, {1, 1}]
  end

  test "bad request GET/POST /api/events", %{conn: conn} do
    conn = get(conn, "/api/event")
    assert conn.status == 400

    conn = post(conn, "/api/event")
    assert conn.status == 400

    conn =
      get(
        conn,
        "/api/event?target_id=#{@id2}&type=0&timestamp=20231001T12:00&user_id=user123&session_id=session456&context=%7B%22key1%22%3A%22value1%22%2C%22key2%22%3A%22value2%22%7D"
      )

    assert conn.status == 400

    conn =
      post(
        conn,
        "/api/event",
        %{
          timestamp: "20231002T12:00:00Z"
        }
      )

    assert conn.status == 400

    with_mock(Mora.ChRepo, [:passthrough],
      insert: fn _changeset -> {:error, "for test db error"} end
    ) do
      log =
        capture_log(fn ->
          conn =
            get(
              conn,
              "/api/event?target_id=#{@id2}&type=0&timestamp=2023-10-01T12:00:00Z&user_id=user123&session_id=session456&context=%7B%22key1%22%3A%22value1%22%2C%22key2%22%3A%22value2%22%7D"
            )

          assert conn.status == 500
        end)

      assert log =~ "[error] Database insert error: \"for test db error\""

      log =
        capture_log(fn ->
          conn =
            post(
              conn,
              "/api/event",
              %{
                target_id: @id2,
                type: 1,
                timestamp: "2023-10-02T12:00:00Z",
                user_id: "user1234",
                session_id: "session456",
                context: %{}
              }
            )

          assert conn.status == 500
        end)

      assert log =~ "[error] Database insert error: \"for test db error\""
    end
  end

  defp count_events(adp_id, target_id) do
    query =
      from s in SignalCxr,
        where: s.target_id == ^target_id and s.adp_id == ^adp_id,
        group_by: s.type,
        select: {s.type, count(s.id)}

    ChRepo.all(query)
  end
end
