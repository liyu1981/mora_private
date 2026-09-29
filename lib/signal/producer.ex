defmodule Mora.Signal.Producer do
  @moduledoc """
  Publishes tracking events to Kafka and returns.

  This is the point of splitting the pixel path: an `<img src>` must not wait on a
  ClickHouse insert. The event is validated and signed by the caller, handed to
  Kafka here, and the pixel is returned. The analytics copy and the budget ledger are
  both written downstream by `Mora.Signal.Consumer`.

  Failures degrade rather than propagate. Losing a tracking event is bad, but failing
  an advertiser's page because the broker is down is worse, so a publish error is
  logged and the pixel is still returned. That does mean the ledger can miss a
  commitment; the sweeper returns those holds rather than leaving budget stranded.

  This uses `brod` directly rather than a Broadway producer. Broadway 1.2 has no
  externally-pushable producer API, and the request path wants the smallest possible
  dependency surface. Broadway is used where it earns its keep: the consumer.
  """

  use GenServer

  require Logger

  @default_topic "mora.signal.cxr"
  @default_partitions 1
  @publish_timeout_ms 1_000
  # brod requires an atom client id, and registers the client under it
  @client_id :mora_signal_producer

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc """
  Publishes an event map to the tracking topic.

  Always returns `:ok`; the caller is a tracking pixel and has nothing useful to do
  with an error.
  """
  @spec publish(map()) :: :ok
  def publish(event \\ %{}, opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)

    case GenServer.call(name, {:publish, event}, @publish_timeout_ms) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.error("Could not publish tracking event: #{inspect(reason)}")
        :ok
    end
  rescue
    e ->
      Logger.error("Could not publish tracking event: #{Exception.message(e)}")
      :ok
  catch
    :exit, reason ->
      # the producer is not running; dropping is better than failing the pixel
      Logger.error("Event producer unavailable: #{inspect(reason)}")
      :ok
  end

  @doc "The topic events are published to."
  def topic(opts \\ []) do
    opts
    |> producer_config()
    |> Keyword.get(:topic, @default_topic)
  end

  @doc """
  Whether a topic producer is running for this process.

  This cannot tell you whether the broker is reachable: brod starts the producer and
  loads metadata in the background, so an unreachable broker still has a live process.
  It answers "is this process able to accept events", not "is Kafka up".
  """
  @spec connected?(atom()) :: boolean()
  def connected?(name \\ __MODULE__), do: GenServer.call(name, :connected)

  @impl true
  def init(opts) do
    state = %{
      client: nil,
      producers: %{},
      config: producer_config(opts),
      published: 0,
      failed: 0
    }

    {:ok, state, {:continue, :connect}}
  end

  @impl true
  def handle_continue(:connect, state) do
    {:noreply, connect(state)}
  end

  @impl true
  def handle_call({:publish, event}, _from, state) do
    case Map.get(state.producers, state.config[:topic]) do
      nil ->
        {:reply, {:error, :not_connected}, %{state | failed: state.failed + 1}}

      _producer ->
        result =
          :brod.produce_sync(
            state.client,
            state.config[:topic],
            partition(event, state),
            event_key(event),
            Jason.encode!(event)
          )

        case result do
          :ok ->
            {:reply, :ok, %{state | published: state.published + 1}}

          {:error, reason} ->
            {:reply, {:error, reason}, %{state | failed: state.failed + 1}}
        end
    end
  end

  def handle_call(:connected, _from, state) do
    ready? =
      case {state.client, Map.get(state.producers, state.config[:topic])} do
        {client, producer} when not is_nil(client) and not is_nil(producer) ->
          Process.alive?(client) and Process.alive?(producer)

        _ ->
          false
      end

    {:reply, ready?, state}
  end

  @impl true
  def handle_info(:reconnect, state) do
    Process.send_after(self(), :reconnect, 5_000)
    {:noreply, connect(state)}
  end

  def handle_info(_msg, state), do: {:noreply, state}

  defp connect(%{client: nil} = state) do
    endpoints = state.config[:kafka_hosts]

    case :brod.start_link_client(endpoints, @client_id, []) do
      {:ok, client} ->
        Logger.info("Event producer connected to Kafka #{inspect(endpoints)}")
        ensure_topic_producer(%{state | client: client})

      {:error, {:already_started, client}} ->
        ensure_topic_producer(%{state | client: client})

      {:error, reason} ->
        Logger.error("Event producer could not reach Kafka: #{inspect(reason)}")
        Process.send_after(self(), :reconnect, 5_000)
        state
    end
  rescue
    e ->
      # a bad Kafka configuration must not stop the ad server from booting: the pixel
      # degrades to dropped events until the broker is reachable
      Logger.error("Event producer could not start: #{Exception.message(e)}")
      Process.send_after(self(), :reconnect, 5_000)
      state
  catch
    :exit, reason ->
      Logger.error("Event producer could not start: #{inspect(reason)}")
      Process.send_after(self(), :reconnect, 5_000)
      state
  end

  # an already-connected client only needs its topic producer (re)checked
  defp connect(%{client: client} = state) when not is_nil(client) do
    ensure_topic_producer(state)
  end

  # brod only loads topic metadata and creates the topic producer when asked, and
  # produce/5 fails with :producer_not_found until it has. Starting it up front means
  # the first pixel of the process does not have to wait for metadata.
  defp ensure_topic_producer(%{client: nil} = state), do: state

  defp ensure_topic_producer(state) do
    case :brod.start_producer(state.client, state.config[:topic], []) do
      # brod 4.x returns bare :ok; the producer pid is not handed back
      :ok ->
        Logger.info("Event producer ready for topic #{state.config[:topic]}")
        %{state | producers: Map.put(state.producers, state.config[:topic], state.client)}

      {:ok, pid} ->
        %{state | producers: Map.put(state.producers, state.config[:topic], pid)}

      {:error, {:producer_already_started, _pid}} ->
        state

      {:error, reason} ->
        Logger.error("Could not start a producer for #{state.config[:topic]}: #{inspect(reason)}")
        Process.send_after(self(), :reconnect, 5_000)
        state
    end
  end

  # Partitioning by publisher keeps one publisher's events ordered, which matters when
  # reconciling a budget ledger.
  defp partition(event, state) do
    count = state.config[:partitions] || @default_partitions
    :erlang.phash2(Map.get(event, "adp_id", ""), count)
  end

  # Keyed by target id so the events for one ad land on one partition and stay in
  # order relative to each other.
  defp event_key(event), do: Map.get(event, "target_id", "")

  defp producer_config(opts) do
    configured =
      :mora
      |> Application.get_env(__MODULE__, [])
      |> Keyword.merge(Keyword.take(opts, [:topic, :kafka_hosts, :partitions]))

    Keyword.merge(
      [
        topic: @default_topic,
        kafka_hosts: [{"localhost", 9092}],
        partitions: @default_partitions
      ],
      configured
    )
  end
end
