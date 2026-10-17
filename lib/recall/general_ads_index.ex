defmodule Mora.Recall.GeneralAdsIndex do
  @moduledoc """
  The ads index Mora recalls from, and how to rebuild it without downtime.

  Recall goes through an **alias** rather than a concrete index name. That is what makes
  a reindex possible without dropping service: build a new physical index, fill it,
  then atomically repoint the alias. Reindexing in place would leave recall returning
  nothing — or worse, a partially written index — for the duration.

  The alias is the only name the serving path knows, so this is invisible to it.
  """

  require Logger

  alias Mora.OpenSearch

  @alias "mora_general_ads"
  @version_prefix "mora_general_ads_v"

  @doc "The alias the serving path searches."
  def index_name, do: @alias

  @doc "The physical index name for a version suffix."
  def physical_name(version), do: "#{@version_prefix}#{version}"

  @doc """
  The current physical index behind the alias, or nil if the alias does not exist.

  OpenSearch answers a request for an alias with a map keyed by the *physical index*,
  whose value holds the `aliases` bound to it. So the physical index is the outer key,
  and the alias name appears inside that map — the two are easy to swap by accident.
  """
  def current do
    case OpenSearch.get("/#{@alias}") do
      {:ok, response} when is_map(response) ->
        Enum.find_value(response, fn
          {index, %{"aliases" => aliases}} when is_map(aliases) ->
            if Map.has_key?(aliases, @alias), do: index

          _ ->
            nil
        end)

      _ ->
        nil
    end
  end

  def mappings do
    # the doc _id will be ad_ad_id
    #
    # `keywords` / `categories` back the two recall query types in
    # Mora.Recall.QueryBuilder (a `match` on keywords, a `term` on categories), so
    # they must be mapped here or those queries can never match anything.
    #
    # The object fields are carried for Mora.Recall.AudienceFilter and
    # Mora.Bidding.Planner, which read them in Elixir from `_source` — they are
    # never used as OpenSearch filters. `enabled: false` keeps them in `_source`
    # without dynamic-mapping them, which is what made mixed-shaped documents
    # conflict (e.g. "mapper [audience_target.and] cannot be changed from long to
    # text"). `dynamic: false` is a safety net for any field added later.
    %{
      dynamic: false,
      properties: %{
        # the document _id; also the tiebreaker for the recall sort, so it must be a
        # mapped (indexed) keyword rather than only living in _source
        ad_ad_id: %{type: "keyword"},
        adp_id: %{type: "keyword"},
        ad_campaign_id: %{type: "keyword"},
        ad_creative_id: %{type: "keyword"},
        # objective is inherited from AdCampaign
        objective: %{type: "keyword"},
        # slots will be a list of slot ids, it may be calculated from placement
        slots: %{type: "keyword"},
        # this will be the combined status: campaign/ad
        status: %{type: "keyword"},
        # recall terms
        keywords: %{type: "text"},
        categories: %{type: "keyword"},
        # the creative's format; a keyword so a future slot↔format filter can use it
        format: %{type: "keyword"},
        # placement is inherited from AdCampaign
        placement: %{type: "object", enabled: false},
        # audience_target is inherited from AdCampaign
        audience_target: %{type: "object", enabled: false},
        landing_spec: %{type: "object", enabled: false},
        # bidding drives Mora.Bidding.Planner: either a fixed bid
        # (cpm/cpc/cpa) or a paced bid (budget + time_range + cost_bias)
        bidding: %{type: "object", enabled: false},
        # creative_spec is rendered into the ad response
        creative_spec: %{type: "object", enabled: false}
      }
    }
  end

  @doc """
  Makes sure the alias exists with the given mappings.

  Creates a physical index and points the alias at it when there is none, and updates
  the mapping of the current index when there already is one. Safe to call repeatedly.
  """
  @spec ensure!(String.t() | nil) :: :ok
  def ensure!(version \\ nil) do
    case current() do
      nil ->
        create_and_alias(version)

      index ->
        # the alias already resolves; make sure the mapping matches
        do_put_mapping(index)
        :ok
    end
  end

  @doc """
  Creates a new physical index with the mappings, without touching the alias.

  This is the first half of a reindex: build and fill a new index while the alias still
  points at the old one, so recall never sees a gap.
  """
  @spec create_physical(String.t() | nil) :: {:ok, String.t()} | {:error, term()}
  def create_physical(version \\ nil) do
    index = physical_name(version || timestamp_version())

    with :ok <- create_index(index),
         :ok <- do_put_mapping(index) do
      {:ok, index}
    end
  end

  # Idempotent: re-running a build with a fixed --version must not fail on an index
  # that already exists.
  defp create_index(index) do
    case OpenSearch.put("/#{index}") do
      {:ok, _} ->
        :ok

      {:error,
       %Snap.ResponseError{
         status: 400,
         raw: %{"error" => %{"type" => "resource_already_exists_exception"}}
       }} ->
        :ok

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "Creates a new physical index and points the alias at it."
  @spec create_and_alias(String.t() | nil) :: :ok
  def create_and_alias(version \\ nil) do
    version = version || timestamp_version()
    index = physical_name(version)

    with :ok <- create_index(index),
         :ok <- do_put_mapping(index),
         {:ok, _} <- swap_alias(index) do
      Logger.info("Created #{index} and pointed #{@alias} at it")
      :ok
    end
  end

  @doc """
  Atomically repoints the alias at `index`.

  OpenSearch applies the alias actions in one update, so a request either sees the old
  index or the new one — never neither.
  """
  @spec swap_alias(String.t()) :: {:ok, term()} | {:error, term()}
  def swap_alias(index) do
    add = %{"add" => %{"index" => index, "alias" => @alias}}

    # the remove action has to name the *concrete* index currently holding the alias;
    # naming the alias itself is rejected by OpenSearch
    actions =
      case current() do
        nil -> [add]
        previous -> [%{"remove" => %{"index" => previous, "alias" => @alias}}, add]
      end

    OpenSearch.post("/_aliases", %{"actions" => actions})
  end

  @doc "Deletes every physical index behind the alias. Used to start a reindex."
  @spec drop_physical() :: :ok
  def drop_physical do
    case current() do
      nil ->
        :ok

      index ->
        OpenSearch.delete("/#{index}")
        Logger.info("Dropped #{index}; #{@alias} now has no index until the next build")
        :ok
    end
  end

  @doc "The physical indices that exist with our prefix, oldest first."
  @spec physical_indices() :: [String.t()]
  def physical_indices do
    case OpenSearch.get("/#{@version_prefix}*") do
      {:ok, response} when is_map(response) -> response |> Map.keys() |> Enum.sort()
      _ -> []
    end
  end

  @doc "Deletes physical indices that no longer sit behind the alias."
  @spec prune_orphans() :: {:ok, [String.t()]}
  def prune_orphans do
    keep = current() |> List.wrap()
    orphans = physical_indices() -- keep

    Enum.each(orphans, &OpenSearch.delete("/#{&1}"))
    {:ok, orphans}
  end

  @doc false
  def do_put_mapping(index) do
    case OpenSearch.put("/#{index}/_mapping", mappings()) do
      {:ok, _} -> :ok
      {_, response} -> raise "Failed to set mapping for #{index}: #{inspect(response)}"
    end
  end

  defp timestamp_version do
    DateTime.utc_now()
    |> DateTime.truncate(:second)
    |> DateTime.to_iso8601()
    |> String.replace(~r/[^0-9]/, "")
  end
end
