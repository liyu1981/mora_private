defmodule Mora.Pulse.Cxr do
  use GenServer

  require Logger

  # public API

  def get_config(p) do
    GenServer.call(p, :get_config)
  end

  def get_data(p, id) do
    GenServer.call(p, {:get_data, id})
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

  # callback implementation

  @impl true
  def init(%{cxr_name: _cxr_name} = config) do
    {:ok,
     %{
       config: config
     }}
  end

  @impl true
  def handle_call({:get_data, id}, _from, %{config: %{cachex_name: cachex_name}} = state) do
    case Cachex.get(cachex_name, id) do
      {:ok, nil} ->
        {:reply, nil, state}

      {:ok, data} ->
        {:reply, data, state}

      {:error, reason} ->
        Logger.error("Cachex get failed: #{inspect(reason)}")
        {:reply, nil, state}
    end
  end

  @impl true
  def handle_call(:get_config, _from, %{config: config} = state) do
    {:reply, config, state}
  end

  @impl true
  def handle_call({:get_ctr, id}, _from, %{config: %{cachex_name: cachex_name}} = state) do
    case Cachex.exists?(cachex_name, id) do
      {:ok, true} ->
        {:ok, %{click: click, impression: impression}} = Cachex.get(cachex_name, id)
        ctr = if impression > 0, do: click / impression, else: 0.0
        {:reply, {:ok, ctr}, state}

      {:ok, false} ->
        {:reply, {:not_found, 0.0}, state}

      {:error, reason} ->
        Logger.error("Cachex get failed: #{inspect(reason)}")
        {:reply, {:error, reason}, state}
    end
  end

  @impl true
  def handle_call({:get_cvr, id}, _from, %{config: %{cachex_name: cachex_name}} = state) do
    case Cachex.exists?(cachex_name, id) do
      {:ok, true} ->
        {:ok, %{click: click, action: action}} = Cachex.get(cachex_name, id)
        cvr = if click > 0, do: action / click, else: 0.0
        {:reply, {:ok, cvr}, state}

      {:ok, false} ->
        {:reply, {:not_found, 0.0}, state}

      {:error, reason} ->
        Logger.error("Cachex get failed: #{inspect(reason)}")
        {:reply, {:error, reason}, state}
    end
  end

  @impl true
  def handle_cast({:add_batch, messages}, %{config: %{cachex_name: cachex_name}} = state) do
    Enum.each(messages, fn message ->
      case Jason.decode(message.data) do
        {:ok, decoded_message} ->
          case decoded_message do
            %{"type" => "impression", "payload" => %{"id" => _, "timestamp" => _} = payload} ->
              {:commit, _} = update_impression(cachex_name, payload)

            %{"type" => "click", "payload" => %{"id" => _, "timestamp" => _} = payload} ->
              {:commit, _} = update_click(cachex_name, payload)

            %{"type" => "action", "payload" => %{"id" => _, "timestamp" => _} = payload} ->
              {:commit, _} = update_action(cachex_name, payload)

            _ ->
              Logger.warning("Unknown msg type", [message])
          end

        {:error, _reason} ->
          Logger.warning("Decode msg failed", [message])
      end
    end)

    {:noreply, state}
  end

  # private functions

  defp update_impression(cachex_name, %{"id" => id} = _payload) do
    Cachex.get_and_update(cachex_name, id, fn
      nil ->
        {:commit, %{impression: 1, click: 0, action: 0}}

      data ->
        {:commit, %{data | impression: data.impression + 1}}
    end)
  end

  defp update_click(m, %{"id" => id} = _payload) do
    Cachex.get_and_update(m, id, fn
      nil ->
        {:commit, %{impression: 0, click: 1, action: 0}}

      data ->
        {:commit, %{data | click: data.click + 1}}
    end)
  end

  defp update_action(m, %{"id" => id} = _payload) do
    Cachex.get_and_update(m, id, fn
      nil ->
        {:commit, %{impression: 0, click: 0, action: 1}}

      data ->
        {:commit, %{data | action: data.action + 1}}
    end)
  end
end
