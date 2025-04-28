defmodule Mora.Common.LruCache do
  use GenServer

  import Mora.Common.Util

  @default_capacity 100

  # API

  def put(pid \\ __MODULE__, key, value) do
    GenServer.call(pid, {:put, key, value})
  end

  def get(pid \\ __MODULE__, key) do
    GenServer.call(pid, {:get, key})
  end

  def delete(pid \\ __MODULE__, key) do
    GenServer.call(pid, {:delete, key})
  end

  def clear(pid \\ __MODULE__) do
    GenServer.call(pid, :clear)
  end

  def all(pid \\ __MODULE__) do
    GenServer.call(pid, :all)
  end

  def start_link(opts) do
    GenServer.start_link(__MODULE__, handle_name_properly(opts))
  end

  # Server

  def init(opts) do
    capacity = Keyword.get(opts, :capacity, @default_capacity)
    # can be a PID or {mod, fun}
    on_evict = Keyword.get(opts, :on_evict)
    {:ok, %{capacity: capacity, table: %{}, order: [], on_evict: on_evict}}
  end

  def handle_call({:put, key, value}, _from, state) do
    new_table = Map.put(state.table, key, value)

    new_order = [key | Enum.reject(state.order, &(&1 == key))]

    {new_order, new_table, state} =
      if length(new_order) > state.capacity do
        [last | rest] = Enum.reverse(new_order)

        case Map.fetch(new_table, last) do
          {:ok, evicted_val} ->
            maybe_notify_eviction(last, evicted_val, state.on_evict)
            {Enum.reverse(rest), Map.delete(new_table, last), state}

          :error ->
            {Enum.reverse(rest), new_table, state}
        end
      else
        {new_order, new_table, state}
      end

    {:reply, :ok, %{state | order: new_order, table: new_table}}
  end

  def handle_call({:get, key}, _from, state) do
    case Map.fetch(state.table, key) do
      {:ok, value} ->
        new_order = [key | Enum.reject(state.order, &(&1 == key))]
        {:reply, {:ok, value}, %{state | order: new_order}}

      :error ->
        {:reply, :not_found, state}
    end
  end

  def handle_call({:delete, key}, _from, state) do
    new_table = Map.delete(state.table, key)
    new_order = Enum.reject(state.order, &(&1 == key))
    {:reply, :ok, %{state | order: new_order, table: new_table}}
  end

  def handle_call(:clear, _from, state) do
    evicted = Map.to_list(state.table)
    Enum.each(evicted, fn {key, value} -> maybe_notify_eviction(key, value, state.on_evict) end)
    {:reply, {:ok, evicted}, %{state | order: [], table: %{}}}
  end

  def handle_call(:all, _from, state) do
    {:reply, Map.to_list(state.table), state}
  end

  defp maybe_notify_eviction(_key, _value, nil), do: :ok

  defp maybe_notify_eviction(key, value, pid) when is_pid(pid) do
    send(pid, {:evicted, key, value})
  end

  defp maybe_notify_eviction(key, value, {mod, fun}) do
    apply(mod, fun, [key, value])
  end
end
