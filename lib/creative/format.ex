defmodule Mora.Creative.Format do
  @moduledoc """
  The closed set of creative formats, and what each one requires.

  A creative's `creative_spec` is a free-form map: keys the system does not model
  survive a round trip untouched. What the *format* adds is a contract over that
  map — which keys must be present for the creative to be renderable, and how the
  rendered creative is shaped for the caller.

  Three consumers read this module, and none of them re-implements the rules:
  `Mora.Campaigns` validates writes, `Mora.Render` shapes responses, and the
  manager form decides which fields to show.

  `image` is the historical implicit format and the default, so rows created before
  formats existed remain valid. The others are opt-in and strict.
  """

  # Internal recall terms, never returned to the caller.
  @internal ~w(keywords categories)

  # `required` entries are `{spec_key, label}`; `any_of` groups are lists of keys,
  # at least one of which must be present. Keeping the labels here lets the
  # validator name a missing field in the operator's terms rather than `image`.
  @formats %{
    image: %{
      label: "Image",
      required: [{"image", "an image URL"}],
      any_of: [],
      fields: ~w(image width height)
    },
    native: %{
      label: "Native",
      required: [{"headline", "a headline"}, {"body", "a body"}],
      any_of: [],
      fields: ~w(headline body image icon cta sponsor)
    },
    video: %{
      label: "Video",
      required: [],
      any_of: [["video_url", "vast_tag"]],
      fields: ~w(video_url vast_tag poster duration)
    },
    html: %{
      label: "HTML5",
      required: [],
      any_of: [["html", "tag_url"]],
      fields: ~w(html tag_url)
    }
  }

  # Explicit order: the enum's `values/0` comes from a map, and map key order is
  # not insertion order, so the UI select would be shuffled run to run.
  @order [:image, :native, :video, :html]

  @doc "The formats a creative may declare, as atoms, in a stable order."
  @spec values() :: [atom()]
  def values, do: @order

  @doc "Whether `format` is one Mora knows."
  @spec known?(term()) :: boolean()
  def known?(format) when is_atom(format), do: Map.has_key?(@formats, format)
  def known?(_format), do: false

  @doc "A human label for a format, for the UI."
  @spec label(atom()) :: String.t()
  def label(format), do: get_in(@formats, [format, :label]) || to_string(format)

  @doc "The spec keys the manager form should offer for a format."
  @spec fields(atom()) :: [String.t()]
  def fields(format), do: get_in(@formats, [format, :fields]) || []

  @doc "The keys a format requires outright."
  @spec required_keys(atom()) :: [String.t()]
  def required_keys(format) do
    @formats
    |> get_in([format, :required])
    |> List.wrap()
    |> Enum.map(&elem(&1, 0))
  end

  @doc "Groups of keys from which a format requires at least one."
  @spec any_of_keys(atom()) :: [[String.t()]]
  def any_of_keys(format) do
    @formats |> get_in([format, :any_of]) |> List.wrap()
  end

  @doc """
  Validates `spec` against `format`.

  Returns `:ok`, or `{:error, message}` naming the first requirement that is not
  met. A `nil` or unknown format is treated as `image`, matching what
  `Mora.Render` does with a document that predates the format field.
  """
  @spec validate(atom() | nil, map()) :: :ok | {:error, String.t()}
  def validate(format, spec) when is_map(spec) do
    format = normalize_format(format)

    case Map.get(@formats, format) do
      nil ->
        {:error, "unknown creative format"}

      entry ->
        spec = stringify(spec)
        missing = for {key, label} <- entry.required, not present?(spec, key), do: label

        grouped =
          for group <- entry.any_of,
              not Enum.any?(group, &present?(spec, &1)),
              do: Enum.join(group, " or ")

        cond do
          missing != [] ->
            {:error, "#{format} creative requires #{Enum.join(missing, ", ")}"}

          grouped != [] ->
            {:error, "#{format} creative requires one of #{Enum.join(grouped, " or ")}"}

          true ->
            :ok
        end
    end
  end

  def validate(_format, _spec), do: {:error, "creative_spec must be a map"}

  @doc """
  Shapes a creative for the ad response.

  The internal recall terms are stripped (as before) and the format is made
  explicit so a publisher SDK knows what it received. Everything else, including
  keys Mora does not model, passes through.
  """
  @spec render(atom() | nil, map()) :: map()
  def render(format, spec) when is_map(spec) do
    spec
    |> stringify()
    |> Map.drop(@internal)
    |> Map.put("format", to_string(normalize_format(format)))
  end

  def render(format, _spec), do: %{"format" => to_string(normalize_format(format))}

  defp normalize_format(nil), do: :image
  defp normalize_format(format) when format in [:image, :native, :video, :html], do: format

  defp normalize_format(format) when is_binary(format) do
    Enum.find(values(), :image, &(to_string(&1) == format))
  end

  defp normalize_format(_other), do: :image

  defp stringify(spec), do: Map.new(spec, fn {key, value} -> {to_string(key), value} end)

  defp present?(spec, key), do: Map.get(spec, key) not in [nil, ""]
end
