defmodule Mora.Signal.Cxr.Db.SignalCxr do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :string, autogenerate: false}
  schema "signal_cxr" do
    field(:target_id, :string)
    field(:type, Ch, type: "Int32")
    field(:timestamp, Ch, type: "DateTime64(3)")
    field(:context, Ch, type: "Map(String, String)")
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
end
