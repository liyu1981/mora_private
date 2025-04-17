defmodule Mora.Db.Ch.SignalCxr do
  use Ecto.Schema
  import Ecto.Changeset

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
    attrs =
      Map.update(attrs, "context", nil, fn
        value when is_binary(value) ->
          case Jason.decode(value) do
            {:ok, decoded} when is_map(decoded) -> decoded
            # fallback to trigger validation error
            _ -> value
          end

        value ->
          value
      end)

    signal_cxr
    |> cast(attrs, [:id, :target_id, :type, :timestamp, :user_id, :session_id, :context])
    |> validate_required([:id, :target_id, :type, :timestamp])
  end
end
