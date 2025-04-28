defmodule Mora.RedixTest do
  use ExUnit.Case
  doctest(Mora.Redix)

  alias Mora.Redix

  setup do
    Redix.command(["FLUSHDB"])
    :ok
  end

  test "ping" do
    assert Redix.command(["PING"]) == {:ok, "PONG"}
  end

  test "set/get" do
    assert Redix.command(["SET", "key1", "value1"]) == {:ok, "OK"}
    assert Redix.command(["GET", "key1"]) == {:ok, "value1"}

    assert Redix.command(["GET", "key2"]) == {:ok, nil}
    assert Redix.command(["SET", "key2", 1001]) == {:ok, "OK"}
    assert Redix.command(["GET", "key2"]) == {:ok, "1001"}
    assert Redix.get("key2") == {:ok, "1001"}

    assert Redix.get_int("key2") == {:ok, 1001}
    assert Redix.get_int("key3") == {:error, "not found"}

    assert Redix.set("key4", 1.01) == {:ok, "OK"}
    assert Redix.get_float("key4") == {:ok, 1.01}

    assert Redix.set("key5", true) == {:ok, "OK"}
    assert Redix.get_boolean("key5") == {:ok, true}
  end

  test "set/get json" do
    assert Redix.set_json("key6", %{a: 1, b: "hello"}) == {:ok, "OK"}
    assert Redix.get_json("key6") == {:ok, %{"a" => 1, "b" => "hello"}}
  end
end
