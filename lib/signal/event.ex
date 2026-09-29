defmodule Mora.Signal.Event do
  @moduledoc """
  The tracking event that crosses Kafka.

  These field names are a wire contract: `Mora.Render` writes them, the tracking pixel
  sends them, `Mora.Signal.Consumer` reads them, and `Mora.Tracking` signs them. They
  used to be string literals repeated across all of those, where a single typo would
  silently drop an impression, fail a signature, or — worst — attribute a charge to
  another advertiser's ad. Keeping the names here makes the contract one edit, and
  makes an unknown payload detectable rather than quietly half-read.

  Money note: `budget_micros` is what the consumer charges the ledger. It is *not* taken
  from the event, because an event is caller-supplied and the charge must come from the
  reservation the serving node created.
  """

  @fields ~w(adp_id source_id ad_ad_id ad_campaign_id slot_id request_id target_id
             user_id session_id type timestamp)

  @doc "The wire field names of an event."
  def fields, do: @fields

  @doc "Fields that must be present for the event to be usable at all."
  def required_fields, do: ~w(adp_id source_id type timestamp target_id)

  @doc """
  Builds a canonical event map, dropping fields that are absent or blank.

  Blank values are dropped rather than sent as empty strings so the consumer can
  distinguish "no user id" from "the empty user id".
  """
  @spec build(map()) :: map()
  def build(attrs) do
    @fields
    |> Enum.map(fn field -> {field, blank_to_nil(fetch(attrs, field))} end)
    |> Enum.reject(fn {_field, value} -> is_nil(value) end)
    |> Map.new()
  end

  # callers hold atom-keyed maps (they come from the pipeline or from literals), so
  # accept either key form rather than silently dropping every field
  defp fetch(attrs, field) do
    case Map.fetch(attrs, field) do
      {:ok, value} -> value
      :error -> Map.get(attrs, safe_atom(field))
    end
  end

  defp safe_atom(field) do
    String.to_existing_atom(field)
  rescue
    ArgumentError -> nil
  end

  @doc "Whether an event carries the fields it needs to be recorded."
  @spec valid?(map()) :: boolean()
  def valid?(payload) when is_map(payload) do
    Enum.all?(required_fields(), fn field ->
      case Map.get(payload, field) do
        nil -> false
        "" -> false
        _value -> true
      end
    end)
  end

  def valid?(_payload), do: false

  @doc "Fetches a field from an event payload."
  @spec get(map(), String.t()) :: term()
  def get(payload, field) when is_map(payload) and is_binary(field), do: Map.get(payload, field)
  def get(_payload, _field), do: nil

  defp blank_to_nil(value) when value in [nil, ""], do: nil
  defp blank_to_nil(value), do: value
end
