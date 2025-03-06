defmodule Mora.RedixTest do
  use ExUnit.Case
  doctest(Mora.Redix)

  alias Mora.Redix

  test "ping" do
    assert Redix.command(["PING"]) == {:ok, "PONG"}
  end

  test "set/get" do
    Redix.del("key1")
    Redix.del("key2")
    Redix.del("key3")
    Redix.del("key4")
    Redix.del("key5")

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
end
