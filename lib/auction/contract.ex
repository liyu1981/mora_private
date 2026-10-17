defmodule Mora.Auction.Contract do
  @moduledoc """
  The canonical internal ad shape.

  Recall projects every OpenSearch hit into this shape, and `Mora.Bidding`,
  `Mora.Auction` and `Mora.Render` all consume it. Before this module existed each
  stage invented its own ad shape, so real documents never matched what the planner
  expected (see `docs/audit.md` A2).

  The planner's expected shape is `%{aid: ..., placement: %{slot_id: ...},
  bidding: %{...}}`, and audience filtering expects `target_spec`; both are produced
  here from the OpenSearch `_source`, so those stages keep working unchanged.
  """

  alias Mora.Fields.Enums.CreativeFormat

  @default_slot_ctr 1.0

  # Reserved expression names. A nested combinator has the same JSON shape as a
  # function leaf (["or", [...]]), so the three reserved names are treated as
  # combinators rather than as function leaves. `Mora.Recall.AudienceUserContext`
  # defines no targeting function with these names.
  @combinators ["and", "or", "not"]

  @type slot :: %{
          required(:id) => String.t(),
          optional(:ctr) => float(),
          optional(:weight) => float()
        }

  @type ad :: %{
          required(:aid) => String.t() | nil,
          required(:adp_id) => String.t() | nil,
          required(:slots) => [slot()],
          required(:placement) => map(),
          required(:target_spec) => term(),
          required(:landing_spec) => map(),
          required(:bidding) => map(),
          optional(:format) => atom() | nil,
          optional(atom()) => term()
        }

  @doc "The CTR assumed for a slot when none is supplied."
  @spec default_slot_ctr() :: float()
  def default_slot_ctr, do: @default_slot_ctr

  @doc """
  Builds the internal ad from an OpenSearch hit, a `Snap.Hit` struct, or a bare
  document map.

  Raises `ArgumentError` if the document has no usable ad id, or if
  `audience_target` is present but unrecognised — callers should fail closed and
  drop the ad rather than widen targeting.
  """
  @spec from_hit(term()) :: ad()
  def from_hit(%{id: id, source: source}), do: from_source(source, id)
  def from_hit(%{source: source}), do: from_source(source)
  def from_hit(source) when is_map(source), do: from_source(source)

  @spec from_source(map(), String.t() | nil) :: ad()
  def from_source(source, id \\ nil) when is_map(source) do
    aid = id || fetch(source, "ad_ad_id")

    if is_nil(aid) do
      raise ArgumentError, "ad document has no ad_ad_id / _id"
    end

    %{
      aid: aid,
      adp_id: fetch(source, "adp_id"),
      ad_campaign_id: fetch(source, "ad_campaign_id"),
      ad_creative_id: fetch(source, "ad_creative_id"),
      objective: fetch(source, "objective"),
      slots: normalize_slots(fetch(source, "slots")),
      placement: normalize_placement(fetch(source, "placement")),
      target_spec: to_expr(fetch(source, "audience_target")),
      landing_spec: to_map(fetch(source, "landing_spec")),
      creative_spec: to_map(fetch(source, "creative_spec")),
      format: to_format(fetch(source, "format")),
      bidding: normalize_bidding(fetch(source, "bidding"))
    }
  end

  # A document written before formats existed has no `format`; `nil` renders as the
  # image default in `Mora.Creative.Format`. An unrecognised string is also nil
  # rather than a raise: one malformed field must not drop the ad from a serve.
  defp to_format(value) when is_atom(value) and not is_nil(value), do: value

  defp to_format(value) when is_binary(value) do
    Enum.find(CreativeFormat.values(), &(to_string(&1) == value))
  end

  defp to_format(_other), do: nil

  @cost_biases ~w(cpm cpc cpa ocpm)

  @doc """
  Normalizes a stored `bidding` document into the atom-keyed map
  `Mora.Bidding.Planner` matches on.

  Two forms are supported, and only present keys are emitted so the planner's
  patterns line up:

    * a fixed bid — `{"cpm": 1.5}` becomes `%{cpm: 1.5}`
    * a paced bid — `{"budget": ..., "time_range": {...}, "cost_bias": "cpm"}`
      becomes `%{budget: ..., time_range: %{from: DateTime, to: DateTime},
      cost_bias: :cpm}`
  """
  @spec normalize_bidding(term()) :: map()
  def normalize_bidding(nil), do: %{}

  def normalize_bidding(%{} = bidding) do
    cond do
      has?(bidding, "cpm") -> %{cpm: to_float(fetch(bidding, "cpm"))}
      has?(bidding, "cpc") -> %{cpc: to_float(fetch(bidding, "cpc"))}
      has?(bidding, "cpa") -> %{cpa: to_float(fetch(bidding, "cpa"))}
      has?(bidding, "ocpm") -> %{ocpm: to_float(fetch(bidding, "ocpm"))}
      true -> normalize_paced_bidding(bidding)
    end
  end

  def normalize_bidding(_other), do: %{}

  defp normalize_paced_bidding(bidding) do
    %{}
    |> maybe_put(:cost_bias, cost_bias(fetch(bidding, "cost_bias")))
    |> maybe_put(:budget, fetch(bidding, "budget") |> to_float_or_nil())
    |> maybe_put(:time_range, time_range(fetch(bidding, "time_range")))
  end

  @doc """
  Promotes a stored `placement` to carry `slot_id` as an atom key, which is what
  `Mora.Bidding.Planner` matches on for paced bids. Other placement keys are kept.
  """
  @spec normalize_placement(term()) :: map()
  def normalize_placement(nil), do: %{}

  def normalize_placement(%{} = placement) do
    case fetch(placement, "slot_id") do
      nil -> placement
      slot_id -> placement |> Map.delete("slot_id") |> Map.put(:slot_id, slot_id)
    end
  end

  def normalize_placement(_other), do: %{}

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp cost_bias(bias) when is_atom(bias), do: bias

  defp cost_bias(bias) when is_binary(bias) do
    if bias in @cost_biases, do: String.to_existing_atom(bias), else: nil
  end

  defp cost_bias(_bias), do: nil

  defp time_range(nil), do: nil

  defp time_range(%{} = range) do
    case {parse_datetime(fetch(range, "from")), parse_datetime(fetch(range, "to"))} do
      {nil, _} -> nil
      {_, nil} -> nil
      {from, to} -> %{from: from, to: to}
    end
  end

  defp time_range(_other), do: nil

  defp parse_datetime(%DateTime{} = dt), do: dt

  defp parse_datetime(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _offset} -> dt
      _ -> nil
    end
  end

  defp parse_datetime(_other), do: nil

  defp to_float(value) when is_float(value), do: value
  defp to_float(value) when is_integer(value), do: value * 1.0
  defp to_float(value) when is_binary(value), do: to_float_or_nil(value) || 0.0
  defp to_float(_value), do: 0.0

  defp to_float_or_nil(value) when is_float(value), do: value
  defp to_float_or_nil(value) when is_integer(value), do: value * 1.0

  defp to_float_or_nil(value) when is_binary(value) do
    case Float.parse(value) do
      {f, _rest} -> f
      :error -> nil
    end
  end

  defp to_float_or_nil(_value), do: nil

  @doc """
  Normalizes slot identifiers into the `%{id: ctr:}` maps the auction algorithms use.

  Accepts bare ids, string-keyed maps and atom-keyed maps, and de-duplicates while
  preserving order.
  """
  @spec normalize_slots(term()) :: [slot()]
  def normalize_slots(slots) when is_list(slots) do
    slots
    |> Enum.map(&normalize_slot/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq_by(& &1.id)
  end

  def normalize_slots(nil), do: []
  def normalize_slots(""), do: []
  def normalize_slots(slots), do: normalize_slots([slots])

  defp normalize_slot(slot) when is_binary(slot) do
    %{id: slot, ctr: @default_slot_ctr, weight: 1.0}
  end

  defp normalize_slot(%{} = slot) do
    case fetch(slot, "id") do
      nil ->
        nil

      id ->
        %{
          id: id,
          ctr: fetch(slot, "ctr") || @default_slot_ctr,
          weight: fetch(slot, "weight") || 1.0
        }
    end
  end

  defp normalize_slot(_), do: nil

  @doc """
  Converts a stored `audience_target` into the expression form
  `Mora.Common.Expression` evaluates.

  An absent or empty target means "everyone", represented as `:all`. An unrecognised
  shape raises so the caller can drop the ad rather than over-deliver.
  """
  @spec to_expr(term()) :: :all | term()
  def to_expr(nil), do: :all
  def to_expr(""), do: :all
  def to_expr(%{} = target) when map_size(target) == 0, do: :all

  def to_expr(%{} = target) do
    cond do
      has?(target, "and") -> {:and, to_expr_list(fetch(target, "and"))}
      has?(target, "or") -> {:or, to_expr_list(fetch(target, "or"))}
      has?(target, "not") -> {:not, to_single_expr(fetch(target, "not"))}
      true -> raise ArgumentError, "unrecognised audience_target: #{inspect(target)}"
    end
  end

  def to_expr(expr) when is_tuple(expr), do: expr
  def to_expr(expr) when is_list(expr), do: to_single_expr(expr)
  def to_expr(other), do: raise(ArgumentError, "unrecognised audience_target: #{inspect(other)}")

  defp to_expr_list(list) when is_list(list), do: Enum.map(list, &to_single_expr/1)

  defp to_single_expr(nil), do: :all
  defp to_single_expr(%{} = target), do: to_expr(target)
  defp to_single_expr({name, args}), do: {name, args}

  # A leaf of the DSL is a `{name, args}` tuple; stored as JSON that is a
  # two-element array, e.g. ["male", []] or ["age_between", [18, 25]].
  defp to_single_expr([name, args]) when name in @combinators and is_list(args) do
    to_expr(%{name => args})
  end

  defp to_single_expr([name, args]) when is_binary(name) and not is_nil(args), do: {name, args}

  defp to_single_expr(list) when is_list(list), do: to_expr_list(list)

  defp to_single_expr(other),
    do: raise(ArgumentError, "unrecognised audience_target: #{inspect(other)}")

  # Fetches by string key, falling back to the atom equivalent, so documents decoded
  # from JSON and documents built in Elixir both work.
  defp fetch(map, key) when is_map(map) do
    case Map.fetch(map, key) do
      {:ok, value} -> value
      :error -> Map.get(map, safe_atom(key))
    end
  end

  defp has?(map, key), do: Map.has_key?(map, key) or Map.has_key?(map, safe_atom(key))

  defp safe_atom(key) do
    String.to_existing_atom(key)
  rescue
    ArgumentError -> nil
  end

  defp to_map(nil), do: %{}
  defp to_map(%{} = map), do: map
  defp to_map(_other), do: %{}
end
