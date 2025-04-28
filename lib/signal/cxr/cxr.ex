defmodule Mora.Signal.Cxr do
  use GenServer
  import Ecto.Query

  require Logger

  alias Mora.ChRepo
  alias Mora.ChRepo.SignalCxr
  alias Mora.ChRepo.SignalCxrType

  import Mora.Common.Util

  # public API

  def add_event(
        p \\ __MODULE__,
        %{
          "type" => _type,
          "payload" => %{"target_id" => _id, "adp_id" => _, "timestamp" => _ts, "context" => _ctx}
        } = event
      ) do
    GenServer.call(p, {:add, event})
  end

  def get_ctr(p \\ __MODULE__, adp_id, target_id) do
    GenServer.call(p, {:get_ctr, adp_id, target_id})
  end

  def get_cvr(p \\ __MODULE__, adp_id, target_id) do
    GenServer.call(p, {:get_cvr, adp_id, target_id})
  end

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, handle_name_properly(opts))
  end

  # callback implementation

  @impl true
  def init(_opts) do
    {:ok, %{}}
  end

  @impl true
  def handle_call(
        {:add,
         %{
           "type" => type,
           "payload" => %{
             "source_id" => source_id,
             "adp_id" => adp_id,
             "target_id" => target_id,
             "timestamp" => ts,
             "context" => ctx
           }
         } = _event},
        _from,
        state
      ) do
    t = SignalCxrType.to_int(type)

    {:ok, r} =
      add_impl(
        %{}
        |> Map.put(:id, Nanoid.generate())
        |> Map.put(:source_id, source_id)
        |> Map.put(:adp_id, adp_id)
        |> Map.put(:target_id, target_id)
        |> Map.put(:type, t)
        |> Map.put(:timestamp, ts)
        |> Map.put(:context, ctx)
      )

    {:reply, r.id, state}
  rescue
    KeyError ->
      Logger.error("KeyError: #{inspect(type)}")
      {:reply, {:error, "KeyError: #{inspect(type)}"}, state}
  end

  @impl true
  def handle_call({:get_ctr, adp_id, target_id}, _from, state) do
    {:reply, get_ctr_impl(adp_id, target_id), state}
  end

  @impl true
  def handle_call({:get_cvr, adp_id, target_id}, _from, state) do
    {:reply, get_cvr_impl(adp_id, target_id), state}
  end

  # private functions

  defp add_impl(attrs) do
    changeset = SignalCxr.changeset(%SignalCxr{}, attrs)
    ChRepo.insert(changeset)
  end

  defp get_ctr_impl(adp_id, target_id) do
    case count_events(adp_id, target_id) do
      [] ->
        {:not_found, 0.0}

      rows ->
        {:ok, calculate_ctr(rows)}
    end
  end

  defp get_cvr_impl(adp_id, target_id) do
    case count_events(adp_id, target_id) do
      [] ->
        {:not_found, 0.0}

      rows ->
        {:ok, calculate_cvr(rows, :action)}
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

  defp calculate_ctr(rows) do
    impression_count =
      Enum.count(rows, fn {type, _} -> type == SignalCxrType.to_int(:impression) end)

    click_count = Enum.count(rows, fn {type, _} -> type == SignalCxrType.to_int(:click) end)

    if impression_count > 0 do
      click_count / impression_count
    else
      0.0
    end
  end

  defp calculate_cvr(rows, :action) do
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
