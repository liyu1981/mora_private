defmodule Mora.ChRepo.SignalCxr do
  use Ecto.Schema
  import Ecto.Changeset

  # ClickHouse does not enforce `null: false` on MergeTree columns, so a missing id
  # used to insert a row with id = nil instead of failing. Generating it here means
  # both ingest paths (the event controller and Mora.Signal.Cxr) always get one,
  # which is what makes event idempotency possible later.
  @primary_key {:id, :string, autogenerate: {__MODULE__, :generate_id, []}}
  schema "signal_cxr" do
    field :adp_id, :string
    field :source_id, :string
    field :target_id, :string
    field :type, Ch, type: "Int32"
    field :timestamp, Ch, type: "DateTime64(3)"
    field :user_id, :string
    field :session_id, :string
    field :context, Ch, type: "Map(String, String)"
  end

  @doc false
  def generate_id, do: Nanoid.generate()

  @doc false
  def changeset(signal_cxr, attrs) do
    context_key =
      cond do
        Map.has_key?(attrs, :context) -> :context
        Map.has_key?(attrs, "context") -> "context"
        true -> nil
      end

    attrs =
      if context_key do
        Map.update(attrs, context_key, nil, fn
          value when is_binary(value) ->
            case Jason.decode(value) do
              {:ok, decoded} when is_map(decoded) -> decoded
              _ -> value
            end

          value ->
            value
        end)
      else
        attrs
      end

    signal_cxr
    |> cast(attrs, [
      :adp_id,
      :source_id,
      :target_id,
      :type,
      :timestamp,
      :user_id,
      :session_id,
      :context
    ])
    |> validate_required([:adp_id, :source_id, :target_id, :type, :timestamp])
  end
end
