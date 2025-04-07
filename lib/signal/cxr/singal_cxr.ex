defmodule Mora.Signal.Cxr.SingalCxr do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :string, autogenerate: false}
  schema "signal_cxr" do
    field(:target_id, :string)
    field(:type, :integer)
    field(:timestamp, :utc_datetime)
    field(:context, :map)
  end

  @doc false
  def changeset(signal_cxr, attrs) do
    signal_cxr
    |> cast(attrs, [:id, :target_id, :type, :timestamp, :context])
    |> validate_required([:id, :target_id, :type, :timestamp])
  end
end
