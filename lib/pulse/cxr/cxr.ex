defmodule Mora.Pulse.Cxr do
  use GenServer

  require Logger

  def get_config(p) do
    GenServer.call(p, :get_config)
  end

  def get_data(p) do
    GenServer.call(p, :get_data)
  end

  def add_batch(p, messages) do
    GenServer.cast(p, {:add_batch, messages})
  end

  def get_ctr(p, id) do
    GenServer.call(p, {:get_ctr, id})
  end

  def get_cvr(p, id) do
    GenServer.call(p, {:get_cvr, id})
  end

  def start_link(%{cxr_name: cxr_name} = opts) do
    GenServer.start_link(__MODULE__, opts, name: cxr_name)
  end

  @impl true
  def init(%{cxr_name: _cxr_name, cachex_name: _cachex_name} = config) do
    {:ok,
     %{
       config: config,
       data: %{}
     }}
  end

  @impl true
  def handle_call(:get_data, _from, %{data: data} = state) do
    {:reply, data, state}
  end

  @impl true
  def handle_call(:get_config, _from, %{config: config} = state) do
    {:reply, config, state}
  end

  def handle_call({:get_ctr, id}, _from, %{data: data} = state) do
    if Map.has_key?(data, id) do
      click = Map.get(data, id) |> Map.get(:click, 0)
      impression = Map.get(data, id) |> Map.get(:impression, 0)
      ctr = if impression > 0, do: click / impression, else: 0.0
      {:reply, {:ok, ctr}, state}
    else
      {:reply, {:not_found, 0.0}, state}
    end
  end

  def handle_call({:get_cvr, id}, _from, %{data: data} = state) do
    if Map.has_key?(data, id) do
      click = Map.get(data, id) |> Map.get(:click, 0)
      action = Map.get(data, id) |> Map.get(:action, 0)
      cvr = if click > 0, do: action / click, else: 0.0
      {:reply, {:ok, cvr}, state}
    else
      {:reply, {:not_found, 0.0}, state}
    end
  end

  @impl true
  def handle_cast({:add_batch, messages}, %{data: data} = state) do
    new_data =
      Enum.reduce(messages, data, fn message, acc_data ->
        case Jason.decode(message.data) do
          {:ok, decoded_message} ->
            case decoded_message do
              %{"type" => "impression", "payload" => %{"id" => _, "timestamp" => _} = payload} ->
                update_impression(acc_data, payload)

              %{"type" => "click", "payload" => %{"id" => _, "timestamp" => _} = payload} ->
                update_click(acc_data, payload)

              %{"type" => "action", "payload" => %{"id" => _, "timestamp" => _} = payload} ->
                update_action(acc_data, payload)

              _ ->
                Logger.warning("Unknown msg type", [message])
                acc_data
            end

          {:error, _reason} ->
            Logger.warning("Decode msg failed", [message])
            acc_data
        end
      end)

    # IO.inspect(new_data, label: "Cxr new state")
    {:noreply, %{state | data: new_data}}
  end

  defp update_impression(m, %{"id" => id} = _payload) do
    Map.update(m, id, %{impression: 1, click: 0, action: 0}, fn data ->
      %{data | impression: data.impression + 1}
    end)
  end

  defp update_click(m, %{"id" => id} = _payload) do
    Map.update(m, id, %{impression: 0, click: 1, action: 0}, fn data ->
      %{data | click: data.click + 1}
    end)
  end

  defp update_action(m, %{"id" => id} = _payload) do
    Map.update(m, id, %{impression: 0, click: 0, action: 1}, fn data ->
      %{data | action: data.action + 1}
    end)
  end
end
