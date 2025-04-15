defmodule Mora.Signal.Cxr do
  use GenServer
  import Ecto.Query

  require Logger

  alias Mora.ChRepo
  alias Mora.Db.Ch.SignalCxr
  alias Mora.Db.Ch.SignalCxrType

  # public API

  def add_event(
        p,
        %{
          "type" => _type,
          "payload" => %{"id" => _id, "timestamp" => _ts, "context" => _ctx}
        } = event
      ) do
    GenServer.cast(p, {:add, event})
  end

  def get_ctr(p, id) do
    GenServer.call(p, {:get_ctr, id})
  end

  def get_cvr(p, id) do
    GenServer.call(p, {:get_cvr, id})
  end

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts)
  end

  # callback implementation

  @impl true
  def init(_opts) do
    {:ok, %{}}
  end

  @impl true
  def handle_cast(
        {:add,
         %{
           "type" => type,
           "payload" => %{"id" => id, "timestamp" => ts, "context" => ctx}
         } = _event},
        state
      ) do
    t = SignalCxrType.to_int(type)

    SignalCxr.add(
      %{}
      |> Map.put(:id, Nanoid.generate())
      |> Map.put(:target_id, id)
      |> Map.put(:type, t)
      |> Map.put(:timestamp, ts)
      |> Map.put(:context, ctx)
    )

    {:noreply, state}
  rescue
    KeyError ->
      Logger.error("KeyError: #{inspect(type)}")
      {:noreply, state}
  end

  @impl true
  def handle_call({:get_ctr, id}, _from, state) do
    {:reply, SignalCxr.get_ctr(id), state}
  end

  @impl true
  def handle_call({:get_cvr, id}, _from, state) do
    {:reply, SignalCxr.get_cvr(id), state}
  end

  # private functions

  def add(attrs) do
    changeset = SignalCxr.changeset(%SignalCxr{}, attrs)
    ChRepo.insert(changeset)
  end

  def get_ctr(id) do
    case count_events(id) do
      [] ->
        {:not_found, 0.0}

      rows ->
        {:ok, calculate_ctr(rows)}
    end
  end

  def get_cvr(id) do
    case count_events(id) do
      [] ->
        {:not_found, 0.0}

      rows ->
        {:ok, calculate_cvr(rows, :action)}
    end
  end

  def count_events(id) do
    query =
      from s in SignalCxr,
        where: s.target_id == ^id,
        group_by: s.type,
        select: {s.type, count(s.id)}

    Mora.ChRepo.all(query)
  end

  def calculate_ctr(rows) do
    impression_count =
      Enum.count(rows, fn {type, _} -> type == SignalCxrType.to_int(:impression) end)

    click_count = Enum.count(rows, fn {type, _} -> type == SignalCxrType.to_int(:click) end)

    if impression_count > 0 do
      click_count / impression_count
    else
      0.0
    end
  end

  def calculate_cvr(rows, :action) do
    click_count =
      Enum.count(rows, fn {type, _} -> type == SignalCxrType.to_int(:click) end)

    action_count =
      Enum.count(rows, fn {type, _} -> type == SignalCxrType.to_int(:action) end)

    if click_count > 0 do
      action_count / click_count
    else
      0.0
    end
  end
end
