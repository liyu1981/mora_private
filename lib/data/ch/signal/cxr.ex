defmodule Mora.Db.Ch.SignalCxr do
  use Ecto.Schema
  import Ecto.Changeset
  import Ecto.Query

  alias Mora.Db.Ch.SignalCxrType

  @primary_key {:id, :string, autogenerate: false}
  schema "signal_cxr" do
    field :target_id, :string
    field :type, Ch, type: "Int32"
    field :timestamp, Ch, type: "DateTime64(3)"
    field :user_id, :string
    field :session_id, :string
    field :context, Ch, type: "Map(String, String)"
  end

  @doc false
  def changeset(signal_cxr, attrs) do
    signal_cxr
    |> cast(attrs, [:id, :target_id, :type, :timestamp, :context])
    |> validate_required([:id, :target_id, :type, :timestamp])
  end

  def add(attrs) do
    changeset = changeset(%__MODULE__{}, attrs)
    Mora.ChRepo.insert(changeset)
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

  # private functions

  def count_events(id) do
    query =
      from(s in __MODULE__,
        where: s.target_id == ^id,
        group_by: s.type,
        select: {s.type, count(s.id)}
      )

    Mora.ChRepo.all(query)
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
