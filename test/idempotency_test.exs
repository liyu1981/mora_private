defmodule Mora.IdempotencyTest do
  use ExUnit.Case

  alias Mora.Idempotency

  @request_key "idem_test_1"

  setup do
    Mora.Redix.del(Idempotency.key(@request_key))
    on_exit(fn -> Mora.Redix.del(Idempotency.key(@request_key)) end)
    :ok
  end

  test "the first claim is fresh" do
    assert {:fresh, token} = Idempotency.claim(@request_key)
    assert is_binary(token)
  end

  test "a second claim while the first is in flight is reported as in flight" do
    {:fresh, _} = Idempotency.claim(@request_key)

    assert {:in_flight, _retry_after} = Idempotency.claim(@request_key)
  end

  test "a completed request replays its stored response" do
    {:fresh, token} = Idempotency.claim(@request_key)
    response = %{"ads" => [%{"ad_id" => "ad1"}], "request_id" => "req1"}
    :ok = Idempotency.complete(@request_key, token, response)

    assert {:replay, ^response} = Idempotency.claim(@request_key)
  end

  test "releasing a claim lets the request be retried" do
    {:fresh, token} = Idempotency.claim(@request_key)
    :ok = Idempotency.release(@request_key, token)

    assert {:fresh, _new_token} = Idempotency.claim(@request_key)
  end

  test "releasing does not steal another caller's claim" do
    {:fresh, _mine} = Idempotency.claim(@request_key)

    :ok = Idempotency.release(@request_key, "some-other-token")

    assert {:in_flight, _} = Idempotency.claim(@request_key)
  end

  test "a released claim is gone even when nothing was stored" do
    {:fresh, token} = Idempotency.claim(@request_key)
    :ok = Idempotency.release(@request_key, token)

    assert {:error, _} = Mora.Redix.get(Idempotency.key(@request_key))
  end

  describe "request_key/1" do
    test "an explicit request id wins" do
      assert Idempotency.request_key(%{request_id: "abc", adp_id: "adp1"}) == "abc"
    end

    test "an empty request id is ignored" do
      key = Idempotency.request_key(%{request_id: "", adp_id: "adp1"})

      assert is_binary(key)
      assert key != ""
    end

    test "identical requests produce the same key" do
      pipeline = %{
        adp_id: "adp1",
        user_id: "u1",
        session_id: "s1",
        objective: "reach",
        auction_type: "gsp",
        recall: %{type: "keyword", expr: ["iphone"]},
        slots: ["slot1"]
      }

      assert Idempotency.request_key(pipeline) ==
               Idempotency.request_key(Map.put(pipeline, :id, "x"))
    end

    test "a different recall spec is a different request" do
      base = %{
        adp_id: "adp1",
        user_id: "u1",
        session_id: "s1",
        objective: "reach",
        auction_type: "gsp",
        slots: ["slot1"]
      }

      iphone = Map.put(base, :recall, %{type: "keyword", expr: ["iphone"]})
      washer = Map.put(base, :recall, %{type: "keyword", expr: ["washer"]})

      refute Idempotency.request_key(iphone) == Idempotency.request_key(washer)
    end

    test "a different user is a different request" do
      base = %{
        adp_id: "adp1",
        session_id: "s1",
        objective: "reach",
        auction_type: "gsp",
        recall: %{type: "keyword", expr: ["iphone"]},
        slots: ["slot1"]
      }

      refute Idempotency.request_key(Map.put(base, :user_id, "u1")) ==
               Idempotency.request_key(Map.put(base, :user_id, "u2"))
    end
  end
end
