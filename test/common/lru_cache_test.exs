defmodule Mora.Common.LruCacheTest do
  use ExUnit.Case

  alias Mora.Common.LruCache

  setup do
    {:ok, pid} = LruCache.start_link(capacity: 2, on_evict: self(), name: :lru_cache_4_test)
    %{pid: pid}
  end

  test "put and get entries", %{pid: pid} do
    assert LruCache.put(pid, :a, 1) == :ok
    assert LruCache.put(pid, :b, 2) == :ok

    assert LruCache.get(pid, :a) == {:ok, 1}
    assert LruCache.get(pid, :b) == {:ok, 2}
  end

  test "evicts least recently used entry when over capacity", %{pid: pid} do
    LruCache.put(pid, :a, 1)
    LruCache.put(pid, :b, 2)
    # :a should be evicted
    LruCache.put(pid, :c, 3)

    assert_receive {:evicted, :a, 1}

    assert LruCache.get(pid, :a) == :not_found
    assert LruCache.get(pid, :b) == {:ok, 2}
    assert LruCache.get(pid, :c) == {:ok, 3}
  end

  test "update access order on get", %{pid: pid} do
    LruCache.put(pid, :a, 1)
    LruCache.put(pid, :b, 2)
    assert LruCache.get(pid, :a) == {:ok, 1}
    # :b should be evicted, :a was used recently
    LruCache.put(pid, :c, 3)

    assert_receive {:evicted, :b, 2}

    assert LruCache.get(pid, :a) == {:ok, 1}
    assert LruCache.get(pid, :b) == :not_found
    assert LruCache.get(pid, :c) == {:ok, 3}
  end

  test "delete removes an item", %{pid: pid} do
    LruCache.put(pid, :a, 1)
    assert LruCache.delete(pid, :a) == :ok
    assert LruCache.get(pid, :a) == :not_found
  end

  test "clear removes all entries", %{pid: pid} do
    LruCache.put(pid, :a, 1)
    LruCache.put(pid, :b, 2)

    {:ok, evicted} = LruCache.clear(pid)

    assert LruCache.get(pid, :a) == :not_found
    assert LruCache.get(pid, :b) == :not_found

    assert Enum.sort(evicted) == [a: 1, b: 2]

    assert_received {:evicted, :a, 1}
    assert_received {:evicted, :b, 2}
  end

  test "all returns all entries", %{pid: pid} do
    LruCache.put(pid, :a, 1)
    LruCache.put(pid, :b, 2)
    # `all/1` is backed by Map.to_list/1, whose order is not part of the API
    assert Enum.sort(LruCache.all(pid)) == [{:a, 1}, {:b, 2}]
  end
end
