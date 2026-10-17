defmodule Mora.Recall.AdsProjector do
  @moduledoc """
  Projects Postgres ad rows into OpenSearch index documents.

  This is the missing link between the campaign tables and recall: without it nothing
  ever writes to the ads index, so recall can only ever return nothing (see
  `docs/audit.md` A6).

  The projector is a pure function so the document shape can be tested without
  OpenSearch, and so the same function can be reused by a CDC/change-data-capture
  feed later.
  """

  @doc """
  Builds the index document for an ad.
  Expects the ad together with its campaign and creative, since `objective`,
  `placement` and `audience_target` are inherited from the campaign.
  """
  @spec to_document(map(), map() | nil, map() | nil) :: map()
  def to_document(ad, campaign, creative) do
    %{
      "ad_ad_id" => fetch(ad, :ad_ad_id),
      "adp_id" => fetch(ad, :adp_id),
      "ad_campaign_id" => fetch(ad, :cid),
      "ad_creative_id" => fetch(ad, :creative_id),
      "objective" => fetch(campaign, :objective),
      "slots" => slots(campaign),
      "status" => status(ad, campaign),
      "keywords" => keywords(creative),
      "categories" => categories(creative),
      "creative_spec" => to_map(fetch(creative, :creative_spec)),
      "format" => format(creative),
      "placement" => to_map(fetch(campaign, :placement)),
      "audience_target" => to_map(fetch(campaign, :audience_target)),
      "landing_spec" => to_map(fetch(ad, :landing_spec)),
      "bidding" => bidding(ad)
    }
  end

  @doc """
  The terms a keyword recall can match on, taken from the creative's spec.

  Without these the `match` query `Mora.Recall.QueryBuilder` builds for
  `recall.type = "keyword"` can never match a document.
  """
  @spec keywords(map() | nil) :: [String.t()]
  def keywords(creative), do: string_list(creative, "keywords")

  @doc "The categories a category recall can match on."
  @spec categories(map() | nil) :: [String.t()]
  def categories(creative), do: string_list(creative, "categories")

  @doc """
  The creative's format as a string, defaulting to `"image"`.

  Documents written before formats existed have no format; recall and the serve
  path must treat them as images rather than as unformatted creatives.
  """
  @spec format(map() | nil) :: String.t()
  def format(creative) do
    case fetch(creative, :format) do
      nil -> "image"
      value when is_atom(value) -> to_string(value)
      value when is_binary(value) -> value
      _other -> "image"
    end
  end

  defp string_list(creative, key) do
    case fetch(creative, :creative_spec) do
      %{} = spec -> spec |> Map.get(key, []) |> List.wrap() |> Enum.map(&to_string/1)
      _ -> []
    end
  end

  @doc """
  The combined status.

  An ad is only recallable as `"active"` when both the ad and its campaign are
  active. Otherwise the first non-active status wins, so a paused campaign is
  reported as such — returning the ad's own status here would mark ads under a
  paused campaign as active and serve them.
  """
  @spec status(map(), map() | nil) :: String.t()
  def status(ad, campaign) do
    cond do
      status_of(ad) != :active -> to_string(status_of(ad))
      status_of(campaign) != :active -> to_string(status_of(campaign))
      true -> "active"
    end
  end

  defp status_of(nil), do: :active
  defp status_of(row), do: fetch(row, :status) || :active

  @doc """
  Derives the slot list a campaign is eligible for, from its placement.

  Supports a single `slot_id` and a list under `slot_ids` or `slots`.
  """
  @spec slots(map() | nil) :: [String.t()]
  def slots(nil), do: []

  def slots(campaign) do
    placement = to_map(fetch(campaign, :placement))

    cond do
      is_list(placement["slots"]) -> Enum.map(placement["slots"], &to_string/1)
      is_list(placement["slot_ids"]) -> Enum.map(placement["slot_ids"], &to_string/1)
      is_binary(placement["slot_id"]) -> [placement["slot_id"]]
      is_list(placement[:slot_id]) -> Enum.map(placement[:slot_id], &to_string/1)
      true -> []
    end
  end

  @doc """
  Builds the `bidding` document from the ad's budget and cost model.

  Two shapes, matching the two branches of `Mora.Bidding.Planner`:

    * fixed bid — `budget: %{"bid": 1.5, "cost_model": "cpm"}` → `%{"cpm": 1.5}`
    * paced bid — `budget: %{"amount": 700, "start_at": ..., "end_at": ...,
      "cost_model": "cpm"}` → `%{"budget": 700, "time_range": %{...},
      "cost_bias": "cpm"}`

  An ad with neither is projected with an empty `bidding`, which means the planner
  will not produce a bid for it — that is a data problem, surfaced rather than hidden.
  """
  @spec bidding(map()) :: map()
  def bidding(ad) do
    budget = to_map(fetch(ad, :budget))
    cost_model = cost_bias(fetch(ad, :cost_model))

    cond do
      is_number(budget["bid"]) and not is_nil(cost_model) ->
        %{Atom.to_string(cost_model) => budget["bid"]}

      is_number(budget["amount"]) and not is_nil(cost_model) and time_range?(budget) ->
        %{
          "budget" => budget["amount"],
          "time_range" => %{
            "from" => budget["start_at"],
            "to" => budget["end_at"]
          },
          "cost_bias" => Atom.to_string(cost_model)
        }

      true ->
        %{}
    end
  end

  defp time_range?(budget) do
    is_binary(budget["start_at"]) and is_binary(budget["end_at"])
  end

  # The DB stores cost_model as an integer enum; an unrecognised value means the ad
  # has no usable cost basis and gets no bid.
  defp cost_bias(:cpm), do: :cpm
  defp cost_bias(:cpc), do: :cpc
  defp cost_bias(:cpa), do: :cpa
  defp cost_bias(:ocpm), do: :ocpm
  defp cost_bias(_other), do: nil

  defp fetch(row, _key) when is_nil(row), do: nil

  defp fetch(row, key) do
    case Map.get(row, key) do
      nil -> Map.get(row, Atom.to_string(key))
      value -> value
    end
  end

  defp to_map(nil), do: %{}
  defp to_map(%{} = map), do: map
  defp to_map(_other), do: %{}
end
