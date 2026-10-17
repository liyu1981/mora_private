defmodule Mora.Campaigns do
  @moduledoc """
  Campaign management: the write side an operator drives.

  Every function is scoped to a publisher (`adp_id`) taken from the caller's token,
  never from a parameter: `ad_ad_id` and friends are nanoids, so an id-only lookup
  fails open — it returns another tenant's row instead of nothing. Isolation is
  enforced here, not assumed (see `test/campaigns_test.exs`).

  Two rules shape the design:

    * **A mutation that changes what recall sees re-projects the affected ads in the
      same transaction as the database write.** Campaign status, placement and
      targeting live in the OpenSearch document (`Mora.Recall.AdsProjector`); a pause
      that does not reach the index is not a pause. If the projection fails, the
      transaction rolls back and the request fails loudly — nothing is half-applied,
      so a retry is safe.
    * **Status changes are verbs, never fields.** `pause` / `resume` / `archive`
      encode the legal transitions; a regular update cannot change status at all, so
      editing a campaign's name cannot accidentally restart delivery, and an archived
      entity stays archived until a new one is created.

  The map columns (`placement`, `audience_target`, `schedule`, `budget`,
  `landing_spec`, `creative_spec`) are validated at write time against what the
  serving path actually reads. Previously any map was accepted and the mistake only
  surfaced — or silently never matched — inside the auction.
  """

  import Ecto.Changeset
  import Ecto.Query

  alias Mora.Auction.Contract
  alias Mora.Audit
  alias Mora.Budget
  alias Mora.Creative.Format
  alias Mora.Fields.Enums.ActiveStatus
  alias Mora.Fields.Enums.CreativeFormat
  alias Mora.Recall.AdsProjector
  alias Mora.Recall.AudienceUserContext
  alias Mora.Repo
  alias Mora.Repo.AdAccount
  alias Mora.Repo.AdAd
  alias Mora.Repo.AdBudgetDailyCap
  alias Mora.Repo.AdCampaign
  alias Mora.Repo.AdCreative

  @objectives ["reach", "conversion"]
  @cost_models [:cpm, :cpc, :cpa, :ocpm]
  @statuses [:active, :inactive, :archived]

  # The legal state machine. An archived entity is terminal: the way back is a new
  # entity, not a resume, so history stays readable and a mistake stays auditable.
  @transitions %{
    pause: %{active: :inactive, inactive: :inactive},
    resume: %{inactive: :active, active: :active},
    archive: %{active: :archived, inactive: :archived, archived: :archived}
  }

  @doc "The campaign objectives the auction understands."
  def objectives, do: @objectives

  @doc """
  The cost models a bid can be priced on.

  `:ocpm` is a conversion-optimized bid billed per impression: the advertiser names
  a target cost per action, and the auction converts it to an eCPM through the
  observed CTR/CVR (`Mora.Auction.Context.genfn_bid/2`). It is a fixed bid only; a
  paced ocpm ad is refused because pacing's anchor is an observed impression price,
  which is the wrong unit for a per-action target.
  """
  def cost_models, do: @cost_models

  @doc "The entity statuses."
  def statuses, do: @statuses

  ## Accounts

  @spec list_accounts(String.t()) :: [AdAccount.t()]
  def list_accounts(adp_id) do
    Repo.all(from a in AdAccount, where: a.adp_id == ^adp_id, order_by: [desc: a.inserted_at])
  end

  @spec get_account(String.t(), String.t()) :: AdAccount.t() | nil
  def get_account(adp_id, id) do
    Repo.one(from a in AdAccount, where: a.adp_id == ^adp_id and a.ad_account_id == ^id)
  end

  @spec create_account(String.t(), map(), keyword()) :: {:ok, AdAccount.t()} | {:error, term()}
  def create_account(adp_id, attrs, opts \\ []) do
    changeset =
      %AdAccount{}
      |> AdAccount.changeset(
        attrs
        |> stringify_keys()
        |> put_id("ad_account_id")
        |> put_tenant(:adp_id, adp_id)
      )
      |> validate_required([:name])
      |> validate_currency()

    # no re-projection: accounts are not served. The audit row is the only extra
    # write, and it still belongs to the same transaction as the change.
    Repo.transaction(fn ->
      case Repo.insert(changeset) do
        {:ok, account} ->
          case Audit.record(%{
                 adp_id: adp_id,
                 actor: actor(opts),
                 action: "create",
                 entity_type: "account",
                 entity_id: account.ad_account_id,
                 changes:
                   new_entity_changes(account, ~w(ad_account_id name currency timezone status))
               }) do
            {:ok, _} -> account
            {:error, reason} -> Repo.rollback(reason)
          end

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
  end

  ## Campaigns

  @spec update_account(String.t(), String.t(), map(), keyword()) ::
          {:ok, AdAccount.t()} | {:error, term()}
  def update_account(adp_id, id, attrs, opts \\ []) do
    attrs = stringify_keys(attrs)

    with %AdAccount{} = account <- get_account(adp_id, id),
         :ok <- check_concurrency(account, attrs) do
      # status is intentionally not cast: accounts are deactivated by explicit
      # decision, not as a side effect of a rename. There is no re-projection
      # either: accounts are not served.
      Repo.transaction(fn ->
        result =
          account
          |> cast(attrs, [:name, :currency, :timezone])
          |> validate_currency()
          |> Repo.update()

        with {:ok, updated} <- result,
             {:ok, _} <-
               Audit.record(%{
                 adp_id: adp_id,
                 actor: actor(opts),
                 action: "update",
                 entity_type: "account",
                 entity_id: updated.ad_account_id,
                 changes: Audit.diff(account, updated)
               }) do
          updated
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)
    else
      nil -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec list_campaigns(String.t(), map()) :: [AdCampaign.t()]
  def list_campaigns(adp_id, filters \\ %{}) do
    AdCampaign
    |> where([c], c.adp_id == ^adp_id)
    |> filter_status(filters)
    |> where_account(filters)
    |> order_by([c], desc: c.inserted_at)
    |> limit(^page_limit(filters))
    |> Repo.all()
  end

  @spec get_campaign(String.t(), String.t()) :: AdCampaign.t() | nil
  def get_campaign(adp_id, id) do
    Repo.one(from c in AdCampaign, where: c.adp_id == ^adp_id and c.ad_campaign_id == ^id)
  end

  @spec create_campaign(String.t(), map(), keyword()) :: {:ok, AdCampaign.t()} | {:error, term()}
  def create_campaign(adp_id, attrs, opts \\ []) do
    attrs =
      attrs
      |> stringify_keys()
      |> put_id("ad_campaign_id")
      |> put_tenant(:adp_id, adp_id)
      |> normalize_campaign_keys()

    with :ok <- require_owned_account(adp_id, fetch(attrs, :ad_account_id)) do
      # no re-projection: a new campaign has no ads yet. The audit row still
      # belongs to the same transaction as the create.
      Repo.transaction(fn ->
        result =
          %AdCampaign{}
          |> AdCampaign.changeset(attrs)
          |> validate_required([:name, :ad_account_id])
          |> validate_objective()
          |> validate_placement()
          |> validate_audience_target()
          |> Repo.insert()

        with {:ok, campaign} <- result,
             {:ok, _} <-
               Audit.record(%{
                 adp_id: adp_id,
                 actor: actor(opts),
                 action: "create",
                 entity_type: "campaign",
                 entity_id: campaign.ad_campaign_id,
                 changes:
                   new_entity_changes(
                     campaign,
                     ~w(ad_campaign_id name objective status ad_account_id)
                   )
               }) do
          campaign
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)
    end
  end

  @spec update_campaign(String.t(), String.t(), map(), keyword()) ::
          {:ok, AdCampaign.t()} | {:error, term()}
  def update_campaign(adp_id, id, attrs, opts \\ []) do
    attrs = stringify_keys(attrs)

    with %AdCampaign{} = campaign <- get_campaign(adp_id, id),
         :ok <- check_concurrency(campaign, attrs),
         :ok <- require_owned_account(adp_id, fetch(attrs, :ad_account_id)) do
      transact_reindex(
        adp_id,
        fn ->
          campaign
          # status is absent by design: use pause/resume/archive
          |> cast(normalize_campaign_keys(attrs), [
            :name,
            :objective,
            :placement,
            :audience_target,
            :ad_account_id
          ])
          |> validate_objective()
          |> validate_placement()
          |> validate_audience_target()
          |> Repo.update()
        end,
        # the campaign's targeting and placement are baked into every ad document
        &campaign_ad_ids(adp_id, &1.ad_campaign_id),
        %{action: :update, entity_type: "campaign", before: campaign, actor: actor(opts)}
      )
    else
      nil -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Applies a status verb (`:pause`, `:resume`, `:archive`) to a campaign.

  The transition is validated against the state machine; an archived campaign
  refuses pause and resume with `{:error, :invalid_transition}`. All of the
  campaign's ads are re-projected, since the status recall matches on is the
  combination of ad and campaign.
  """
  @spec set_campaign_status(String.t(), String.t(), :pause | :resume | :archive, keyword()) ::
          {:ok, AdCampaign.t()} | {:error, term()}
  def set_campaign_status(adp_id, id, verb, opts \\ [])
      when verb in [:pause, :resume, :archive] do
    with %AdCampaign{} = campaign <- get_campaign(adp_id, id),
         {:ok, status} <- next_status(campaign.status, verb) do
      transact_reindex(
        adp_id,
        fn ->
          campaign
          |> change(%{status: status})
          |> Repo.update()
        end,
        &campaign_ad_ids(adp_id, &1.ad_campaign_id),
        %{action: verb, entity_type: "campaign", before: campaign, actor: actor(opts)}
      )
    else
      nil -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  ## Creatives

  @spec list_creatives(String.t(), map()) :: [AdCreative.t()]
  def list_creatives(adp_id, filters \\ %{}) do
    AdCreative
    |> where([c], c.adp_id == ^adp_id)
    |> filter_status(filters)
    |> where_account(filters)
    |> order_by([c], desc: c.inserted_at)
    |> limit(^page_limit(filters))
    |> Repo.all()
  end

  @spec get_creative(String.t(), String.t()) :: AdCreative.t() | nil
  def get_creative(adp_id, id) do
    Repo.one(from c in AdCreative, where: c.adp_id == ^adp_id and c.ad_creative_id == ^id)
  end

  @spec create_creative(String.t(), map(), keyword()) :: {:ok, AdCreative.t()} | {:error, term()}
  def create_creative(adp_id, attrs, opts \\ []) do
    attrs =
      attrs
      |> stringify_keys()
      |> put_id("ad_creative_id")
      |> put_tenant(:adp_id, adp_id)
      |> normalize_campaign_keys()
      |> atomize("format", CreativeFormat.values())

    with :ok <- require_owned_account(adp_id, fetch(attrs, :ad_account_id)) do
      # no re-projection: a new creative is used by no ads yet
      Repo.transaction(fn ->
        result =
          %AdCreative{}
          |> AdCreative.changeset(attrs)
          |> validate_required([:name])
          |> validate_creative_spec()
          |> Repo.insert()

        with {:ok, creative} <- result,
             {:ok, _} <-
               Audit.record(%{
                 adp_id: adp_id,
                 actor: actor(opts),
                 action: "create",
                 entity_type: "creative",
                 entity_id: creative.ad_creative_id,
                 changes: new_entity_changes(creative, ~w(ad_creative_id name status format))
               }) do
          creative
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)
    end
  end

  @spec update_creative(String.t(), String.t(), map(), keyword()) ::
          {:ok, AdCreative.t()} | {:error, term()}
  def update_creative(adp_id, id, attrs, opts \\ []) do
    attrs = stringify_keys(attrs)

    with %AdCreative{} = creative <- get_creative(adp_id, id),
         :ok <- check_concurrency(creative, attrs) do
      transact_reindex(
        adp_id,
        fn ->
          creative
          # the creative is the only entity whose status an update may change:
          # it has no delivery to pause, it is content rather than a flight
          |> cast(
            attrs
            |> normalize_campaign_keys()
            |> atomize_status()
            |> atomize("format", CreativeFormat.values()),
            [:name, :status, :format, :creative_spec, :ad_account_id]
          )
          |> validate_status()
          |> validate_creative_spec()
          |> Repo.update()
        end,
        # the keywords a recall matches on live in the creative's projected spec
        &creative_ad_ids(adp_id, &1.ad_creative_id),
        %{action: :update, entity_type: "creative", before: creative, actor: actor(opts)}
      )
    else
      nil -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  ## Ads

  @spec list_ads(String.t(), map()) :: [AdAd.t()]
  def list_ads(adp_id, filters \\ %{}) do
    AdAd
    |> where([a], a.adp_id == ^adp_id)
    |> filter_status(filters)
    |> where_campaign(filters)
    |> order_by([a], desc: a.inserted_at)
    |> limit(^page_limit(filters))
    |> Repo.all()
  end

  @spec get_ad(String.t(), String.t()) :: AdAd.t() | nil
  def get_ad(adp_id, id) do
    Repo.one(from a in AdAd, where: a.adp_id == ^adp_id and a.ad_ad_id == ^id)
  end

  @spec create_ad(String.t(), map(), keyword()) :: {:ok, AdAd.t()} | {:error, term()}
  def create_ad(adp_id, attrs, opts \\ []) do
    attrs =
      attrs
      |> stringify_keys()
      |> put_id("ad_ad_id")
      |> put_tenant(:adp_id, adp_id)
      |> normalize_ad_keys()

    with :ok <- require_owned_campaign(adp_id, fetch(attrs, :cid)),
         :ok <- require_owned_creative(adp_id, fetch(attrs, :creative_id)),
         :ok <-
           require_ocpm_objective(adp_id, fetch(attrs, :cid), fetch(attrs, :cost_model)) do
      transact_reindex(
        adp_id,
        fn ->
          %AdAd{}
          |> AdAd.changeset(attrs)
          |> validate_required([:cid])
          |> validate_cost_model()
          |> validate_landing_spec()
          |> validate_schedule()
          |> validate_bidding()
          |> Repo.insert()
        end,
        &[&1.ad_ad_id],
        %{action: :create, entity_type: "ad", before: nil, actor: actor(opts)}
      )
    end
  end

  @spec update_ad(String.t(), String.t(), map(), keyword()) :: {:ok, AdAd.t()} | {:error, term()}
  def update_ad(adp_id, id, attrs, opts \\ []) do
    attrs = stringify_keys(attrs)

    with %AdAd{} = ad <- get_ad(adp_id, id),
         :ok <- check_concurrency(ad, attrs),
         :ok <- require_owned_campaign(adp_id, fetch(attrs, :cid)),
         :ok <- require_owned_creative(adp_id, fetch(attrs, :creative_id)),
         :ok <-
           require_ocpm_objective(
             adp_id,
             fetch(attrs, :cid) || ad.cid,
             fetch(attrs, :cost_model) || ad.cost_model
           ) do
      transact_reindex(
        adp_id,
        fn ->
          ad
          # status is absent by design: use pause/resume/archive
          |> cast(normalize_ad_keys(attrs), [
            :cid,
            :creative_id,
            :cost_model,
            :landing_spec,
            :budget,
            :schedule
          ])
          |> validate_cost_model()
          |> validate_landing_spec()
          |> validate_schedule()
          |> validate_bidding()
          |> Repo.update()
        end,
        &[&1.ad_ad_id],
        %{action: :update, entity_type: "ad", before: ad, actor: actor(opts)}
      )
    else
      nil -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Applies a status verb to an ad, re-projecting it so recall sees the change
  immediately.
  """
  @spec set_ad_status(String.t(), String.t(), :pause | :resume | :archive, keyword()) ::
          {:ok, AdAd.t()} | {:error, term()}
  def set_ad_status(adp_id, id, verb, opts \\ []) when verb in [:pause, :resume, :archive] do
    with %AdAd{} = ad <- get_ad(adp_id, id),
         {:ok, status} <- next_status(ad.status, verb) do
      transact_reindex(
        adp_id,
        fn ->
          ad
          |> change(%{status: status})
          |> Repo.update()
        end,
        &[&1.ad_ad_id],
        %{action: verb, entity_type: "ad", before: ad, actor: actor(opts)}
      )
    else
      nil -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  ## Budget

  @doc """
  The ad's daily budget position: the cap, what has been spent, what is held by
  outstanding reservations, and what may still be spent.

  A missing cap row means the ad is not budget-controlled and will not bid — that
  is reported as `controlled?: false` rather than dressed up as unlimited budget.
  """
  @spec ad_budget(String.t(), String.t(), Date.t() | nil) :: {:ok, map()} | {:error, term()}
  def ad_budget(adp_id, ad_id, day \\ nil) do
    case get_ad(adp_id, ad_id) do
      %AdAd{} = ad ->
        cap = Budget.cap(ad_id, adp_id, day)

        {:ok,
         %{
           ad: ad,
           day: Budget.today(day),
           currency: (cap && cap.currency) || "USD",
           controlled?: not is_nil(cap),
           cap_micros: cap && cap.cap_micros,
           spent_micros: cap && cap.spent_micros,
           reserved_micros: cap && cap.reserved_micros,
           available_micros: cap && AdBudgetDailyCap.available_micros(cap)
         }}

      nil ->
        {:error, :not_found}
    end
  end

  @doc """
  Sets the ad's daily cap through `Mora.Budget.set_cap/1`, which owns the raise-only
  and explicit-reset semantics. `reset: true` deliberately starts the day over and
  closes outstanding reservations in the same transaction.
  """
  @spec set_ad_budget(String.t(), String.t(), map(), keyword()) :: {:ok, map()} | {:error, term()}
  def set_ad_budget(adp_id, ad_id, attrs, opts \\ []) do
    with %AdAd{} = ad <- get_ad(adp_id, ad_id),
         {:ok, amount} <- parse_amount(fetch(attrs, :cap_amount)) do
      # set_cap runs its own transaction, which nests inside this one: the audit
      # row and the cap change commit or roll back together. The "before" is the
      # cap as it stood, so the recorded change is the raise (or the cut).
      before_cap = Budget.cap(ad_id, adp_id, fetch(attrs, :day))

      Repo.transaction(fn ->
        set_result =
          Budget.set_cap(%{
            ad_ad_id: ad_id,
            adp_id: adp_id,
            ad_campaign_id: ad.cid,
            cap_amount: amount,
            currency: fetch(attrs, :currency) || "USD",
            day: fetch(attrs, :day),
            reset: fetch(attrs, :reset) == true
          })

        with {:ok, _cap} <- set_result,
             {:ok, _} <-
               Audit.record(%{
                 adp_id: adp_id,
                 actor: actor(opts),
                 action: "set_budget",
                 entity_type: "ad",
                 entity_id: ad_id,
                 changes:
                   budget_changes(before_cap, Budget.cap(ad_id, adp_id, fetch(attrs, :day)))
               }) do
          :ok
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

      ad_budget(adp_id, ad_id, fetch(attrs, :day))
    else
      nil -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  ## Internals

  # The budget audit records the cap that moved — from nothing to a first cap, or
  # from one cap to the next. Only the cap and its day: spend lives in the ledger
  # and does not belong duplicated here.
  defp budget_changes(nil, after_cap) when not is_nil(after_cap) do
    %{"cap_micros" => [nil, after_cap.cap_micros], "day" => [nil, after_cap.day]}
  end

  defp budget_changes(before_cap, after_cap) do
    %{}
    |> maybe_change(
      "cap_micros",
      before_cap && before_cap.cap_micros,
      after_cap && after_cap.cap_micros
    )
    |> maybe_change("day", before_cap && before_cap.day, after_cap && after_cap.day)
  end

  defp maybe_change(changes, field, old, new) do
    if old == new do
      changes
    else
      Map.put(changes, field, [Audit.encode_value(old), Audit.encode_value(new)])
    end
  end

  # Who made this change: the caller says, and the fallback admits what it does
  # not know rather than inventing an operator.
  defp actor(opts), do: Keyword.get(opts, :actor, "unknown")

  # Runs the write, the audit record and the re-projection in one transaction. A
  # projection failure rolls the write back, so the request either applies
  # everywhere or nowhere. The residual risk — the projection succeeding and the
  # commit failing — leaves the index ahead of Postgres, which `mix mora.index_ads`
  # reconciles; the opposite order would leave a paused campaign serving, which is
  # worse.
  #
  # The audit row is written here too: a change that cannot be attributed must not
  # be applied. An audit failure rolls the whole thing back.
  #
  # `audit` is %{action:, entity_type:, before:, actor:}. `before` is the row as it
  # was, so the recorded change is the diff; for a create it is nil and the new
  # values are recorded. The entity id is taken from the written row, so an audit
  # row can never name an entity other than the one it describes.
  defp transact_reindex(adp_id, write_fun, ad_ids_fun, audit) do
    Repo.transaction(fn ->
      case write_fun.() do
        {:ok, row} ->
          # a projection error is always reported as :index_failed, whatever the
          # underlying reason, so the caller maps it to a 503 without leaking the
          # reason (an internal detail in a response is a gift to an attacker)
          case indexer().reindex_ads(adp_id, ad_ids_fun.(row)) do
            {:ok, _count} ->
              case record_audit(adp_id, audit, row) do
                {:ok, _} -> row
                {:error, reason} -> Repo.rollback(reason)
              end

            {:error, _reason} ->
              Repo.rollback(:index_failed)
          end

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
  end

  # A create has no "before"; the recorded change is the row's own fields, minus
  # the bookkeeping columns that say nothing an operator asked for. The
  # explicit-field variant (`new_entity_changes/2`) is used where a tighter field
  # list is wanted.
  defp record_audit(adp_id, %{before: nil} = audit, row) do
    changes =
      struct(row.__struct__)
      |> Audit.diff(row)
      |> Map.drop(["adp_id", "inserted_at", "updated_at"])

    do_record_audit(adp_id, audit, row, changes)
  end

  defp record_audit(adp_id, audit, row) do
    do_record_audit(adp_id, audit, row, Audit.diff(audit.before, row))
  end

  # The fields worth recording on a create, given explicitly so the diff cannot
  # drift into capturing timestamps or the tenant column. Field names arrive as
  # strings (from ~w) but struct keys are atoms, so they are resolved before the
  # take; every name here is a schema field, so the atom already exists.
  defp new_entity_changes(row, fields) do
    atom_fields = Enum.map(fields, &String.to_existing_atom/1)

    row
    |> Map.take(atom_fields)
    |> Map.new(fn {field, value} -> {Atom.to_string(field), Audit.encode_value(value)} end)
  end

  defp do_record_audit(adp_id, audit, row, changes) do
    Audit.record(%{
      adp_id: adp_id,
      actor: audit.actor,
      action: to_string(audit.action),
      entity_type: audit.entity_type,
      entity_id: entity_id(row),
      changes: changes
    })
  end

  defp entity_id(%AdAccount{ad_account_id: id}), do: id
  defp entity_id(%AdCampaign{ad_campaign_id: id}), do: id
  defp entity_id(%AdCreative{ad_creative_id: id}), do: id
  defp entity_id(%AdAd{ad_ad_id: id}), do: id
  # the budget row names its ad, which is the entity an operator recognizes
  defp entity_id(%{ad_ad_id: id}), do: id

  # A seam so tests can run the whole write path without an OpenSearch to talk to.
  defp indexer, do: Application.get_env(:mora, :ads_indexer, Mora.Recall.AdsIndexer)

  defp campaign_ad_ids(adp_id, campaign_id) do
    Repo.all(
      from a in AdAd, where: a.adp_id == ^adp_id and a.cid == ^campaign_id, select: a.ad_ad_id
    )
  end

  defp creative_ad_ids(adp_id, creative_id) do
    Repo.all(
      from a in AdAd,
        where: a.adp_id == ^adp_id and a.creative_id == ^creative_id,
        select: a.ad_ad_id
    )
  end

  defp next_status(current, verb) do
    case Map.get(@transitions[verb], current) do
      nil -> {:error, :invalid_transition}
      status -> {:ok, status}
    end
  end

  # Optimistic concurrency: a client that sends back the `updated_at` it read gets
  # a 409 rather than silently overwriting a concurrent edit. The timestamps are
  # microsecond-precise (see the PreciseTimestampsForManagerTables migration), so a
  # double-submit two milliseconds apart is still distinguishable.
  defp check_concurrency(row, attrs) do
    case fetch(attrs, :expected_updated_at) do
      nil ->
        :ok

      expected when is_binary(expected) ->
        with {:ok, naive} <- NaiveDateTime.from_iso8601(expected),
             :eq <- NaiveDateTime.compare(row.updated_at, naive) do
          :ok
        else
          _ -> {:error, :stale}
        end

      _ ->
        {:error, {:validation, "expected_updated_at must be an ISO8601 timestamp"}}
    end
  end

  defp require_owned_account(_adp_id, id) when id in [nil, ""], do: :ok

  defp require_owned_account(adp_id, account_id) do
    if get_account(adp_id, account_id),
      do: :ok,
      else: {:error, {:unknown_account, account_id}}
  end

  defp require_owned_campaign(_adp_id, id) when id in [nil, ""], do: :ok

  defp require_owned_campaign(adp_id, campaign_id) do
    if get_campaign(adp_id, campaign_id),
      do: :ok,
      else: {:error, {:unknown_campaign, campaign_id}}
  end

  defp require_owned_creative(_adp_id, id) when id in [nil, ""], do: :ok

  defp require_owned_creative(adp_id, creative_id) do
    if get_creative(adp_id, creative_id),
      do: :ok,
      else: {:error, {:unknown_creative, creative_id}}
  end

  # --- map-column validation --------------------------------------------------
  #
  # These check the shapes the serving path actually reads. An ad that fails them
  # would be accepted, indexed, and then either never match or raise mid-auction —
  # so the error belongs at write time, where the operator is.

  defp validate_objective(changeset) do
    case get_field(changeset, :objective) do
      nil ->
        changeset

      objective when objective in @objectives ->
        changeset

      other ->
        add_error(
          changeset,
          :objective,
          "must be one of #{inspect(@objectives)}, got: #{inspect(other)}"
        )
    end
  end

  # A campaign that names no slot can never be recalled: the auction is asked for
  # slots, and an ad that is eligible for none of them is invisible.
  defp validate_placement(changeset) do
    placement = get_field(changeset, :placement) || %{}

    cond do
      not is_map(placement) ->
        add_error(changeset, :placement, "must be a map with a slot_id or slot_ids")

      AdsProjector.slots(%{placement: placement}) == [] ->
        add_error(
          changeset,
          :placement,
          "must name at least one slot: {\"slot_id\": ...} or {\"slot_ids\": [...]}"
        )

      true ->
        changeset
    end
  end

  # The audience target must both parse as an expression and name only functions
  # (and, for the generic predicates, attributes) that exist, or the audience filter
  # drops the ad (or raises) at serve time.
  defp validate_audience_target(changeset) do
    target = get_field(changeset, :audience_target)

    try do
      case AudienceUserContext.validate(Contract.to_expr(target)) do
        :ok -> changeset
        {:error, message} -> add_error(changeset, :audience_target, message)
      end
    rescue
      e in ArgumentError -> add_error(changeset, :audience_target, Exception.message(e))
    end
  end

  defp validate_creative_spec(changeset) do
    spec = get_field(changeset, :creative_spec) || %{}

    cond do
      not is_map(spec) ->
        add_error(changeset, :creative_spec, "must be a map")

      bad_string_list?(fetch(spec, :keywords)) ->
        add_error(changeset, :creative_spec, "keywords must be a list of strings")

      bad_string_list?(fetch(spec, :categories)) ->
        add_error(changeset, :creative_spec, "categories must be a list of strings")

      true ->
        validate_creative_format(changeset, spec)
    end
  end

  # The format's own contract: an image needs an image, a video needs a file or a
  # VAST tag, and so on. `Mora.Creative.Format` owns the rules so the form and the
  # response shape cannot drift from what a write is allowed to store.
  defp validate_creative_format(changeset, spec) do
    format = get_field(changeset, :format) || :image

    case Format.validate(format, spec) do
      :ok -> changeset
      {:error, message} -> add_error(changeset, :creative_spec, message)
    end
  end

  defp bad_string_list?(nil), do: false
  defp bad_string_list?(list) when is_list(list), do: Enum.any?(list, &(not is_binary(&1)))
  defp bad_string_list?(_other), do: true

  # Without a landing URL the rendered ad has nowhere to send a click.
  defp validate_landing_spec(changeset) do
    spec = get_field(changeset, :landing_spec) || %{}

    cond do
      not is_map(spec) ->
        add_error(changeset, :landing_spec, "must be a map")

      not (is_binary(fetch(spec, :url)) and fetch(spec, :url) != "") ->
        add_error(changeset, :landing_spec, "must include a url")

      true ->
        changeset
    end
  end

  # A flight window that does not parse, or runs backwards, would be read as "no
  # window" by Mora.Auction.Contract, silently extending the flight forever.
  defp validate_schedule(changeset) do
    schedule = get_field(changeset, :schedule) || %{}

    case is_map(schedule) do
      false ->
        add_error(changeset, :schedule, "must be a map with from/to timestamps")

      true ->
        with {:ok, from} <- parse_time(fetch(schedule, :from)),
             {:ok, to} <- parse_time(fetch(schedule, :to)),
             :lt <- DateTime.compare(from, to) do
          changeset
        else
          _ -> add_error(changeset, :schedule, "must include ISO8601 from < to")
        end
    end
  end

  # The ad must project into a bid the planner can place: a fixed bid with a cost
  # model the projector can price, or a paced amount with a flight window. An ad
  # that projects an empty `bidding` never bids, which is a data problem that
  # belongs here rather than a mystery at serve time.
  defp validate_bidding(changeset) do
    budget = get_field(changeset, :budget)
    cost_model = get_field(changeset, :cost_model)
    bidding = AdsProjector.bidding(%{budget: budget, cost_model: cost_model})

    cond do
      cost_model == :ocpm and paced?(budget) ->
        add_error(
          changeset,
          :budget,
          "an ocpm ad must use a fixed target-cost bid, not a paced amount"
        )

      map_size(bidding) == 0 ->
        add_error(
          changeset,
          :budget,
          ~s(must be a fixed bid {"bid": ...} or a paced ) <>
            ~s({"amount": ..., "start_at": ..., "end_at": ...}, ) <>
            "with a cost model of #{inspect(@cost_models)}"
        )

      true ->
        changeset
    end
  end

  defp paced?(budget) when is_map(budget), do: fetch(budget, :amount) not in [nil, ""]
  defp paced?(_budget), do: false

  # OCPM optimizes toward an action, so an ocpm ad under a reach campaign is a
  # misconfiguration the auction cannot honour. The campaign is loaded because
  # `objective` lives there, not on the ad.
  defp require_ocpm_objective(_adp_id, _campaign_id, cost_model)
       when cost_model not in [:ocpm, "ocpm"],
       do: :ok

  defp require_ocpm_objective(adp_id, campaign_id, _cost_model) do
    case Repo.one(
           from c in AdCampaign,
             where: c.adp_id == ^adp_id and c.ad_campaign_id == ^campaign_id,
             select: c.objective
         ) do
      "conversion" ->
        :ok

      # ownership and cid validity are checked separately; a missing campaign is not
      # this check's error to report
      nil ->
        :ok

      _other ->
        {:error, {:validation, "an ocpm ad requires a campaign with the conversion objective"}}
    end
  end

  defp validate_cost_model(changeset) do
    case get_field(changeset, :cost_model) do
      nil ->
        changeset

      model when model in @cost_models ->
        changeset

      other ->
        add_error(
          changeset,
          :cost_model,
          "must be one of #{inspect(@cost_models)}, got: #{inspect(other)}"
        )
    end
  end

  defp validate_currency(changeset) do
    case get_field(changeset, :currency) do
      nil ->
        changeset

      currency when is_binary(currency) and byte_size(currency) == 3 ->
        changeset

      other ->
        add_error(changeset, :currency, "must be a 3-letter ISO code, got: #{inspect(other)}")
    end
  end

  defp validate_status(changeset) do
    case get_field(changeset, :status) do
      nil ->
        changeset

      status when status in @statuses ->
        changeset

      other ->
        add_error(
          changeset,
          :status,
          "must be one of #{inspect(@statuses)}, got: #{inspect(other)}"
        )
    end
  end

  defp parse_amount(amount) when is_number(amount), do: {:ok, amount}

  defp parse_amount(amount) when is_binary(amount) do
    case Float.parse(amount) do
      {f, ""} -> {:ok, f}
      _ -> {:error, {:validation, "cap_amount must be a number"}}
    end
  end

  defp parse_amount(_other), do: {:error, {:validation, "cap_amount must be a number"}}

  defp parse_time(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _offset} -> {:ok, dt}
      _ -> :error
    end
  end

  defp parse_time(%DateTime{} = dt), do: {:ok, dt}
  defp parse_time(_other), do: :error

  # --- query helpers ----------------------------------------------------------

  defp filter_status(query, %{status: status}) when is_binary(status) do
    case cast_status(status) do
      {:ok, atom} -> where(query, [x], x.status == ^atom)
      :error -> query
    end
  end

  defp filter_status(query, %{"status" => status}), do: filter_status(query, %{status: status})
  defp filter_status(query, _filters), do: query

  # The Ecto enum type casts atoms and integers, not the strings a JSON body
  # carries, so the filter does its own string lookup.
  defp cast_status(value) when is_binary(value) do
    Enum.find_value(ActiveStatus.values(), :error, fn atom ->
      if to_string(atom) == value, do: {:ok, atom}
    end)
  end

  # JSON bodies carry "status" => "active"; the Ecto enum only casts atoms, so the
  # string is resolved to its atom before the cast rather than failing it.
  defp atomize_status(attrs) do
    attrs
    |> stringify_keys()
    |> atomize("status", ActiveStatus.values())
  end

  defp atomize(attrs, key, allowed) do
    case Map.get(attrs, key) do
      value when is_binary(value) ->
        atom = Enum.find(allowed, &(to_string(&1) == value))

        if atom do
          Map.put(attrs, key, atom)
        else
          # an unrecognised string is left in place so the changeset rejects it
          # with the field named, rather than silently defaulting
          attrs
        end

      _ ->
        attrs
    end
  end

  defp where_account(query, %{account_id: id}) when is_binary(id) do
    where(query, [x], x.ad_account_id == ^id)
  end

  defp where_account(query, %{"account_id" => id}), do: where_account(query, %{account_id: id})
  defp where_account(query, _filters), do: query

  defp where_campaign(query, %{campaign_id: id}) when is_binary(id) do
    where(query, [x], x.cid == ^id)
  end

  defp where_campaign(query, %{"campaign_id" => id}),
    do: where_campaign(query, %{campaign_id: id})

  defp where_campaign(query, _filters), do: query

  # A management list is an operator's screen, not a data export: bounded by default.
  defp page_limit(filters) do
    case fetch(filters, :limit) do
      n when is_integer(n) ->
        min(n, 200)

      n when is_binary(n) ->
        case Integer.parse(n) do
          {i, ""} -> min(i, 200)
          _ -> 50
        end

      _ ->
        50
    end
  end

  # Generates the primary key when the caller did not supply one. Both key forms
  # are checked because JSON bodies arrive string-keyed.
  defp put_id(attrs, key) do
    if fetch(attrs, key) do
      attrs
    else
      Map.put(attrs, key, Nanoid.generate())
    end
  end

  # --- input key normalization -------------------------------------------------
  #
  # --- input normalization -----------------------------------------------------
  #
  # JSON bodies arrive string-keyed, and Ecto refuses a map with mixed key types.
  # The boundary normalizes to string keys once — the generated id and the token's
  # tenant included — and renames the API's vocabulary (`account_id`,
  # `campaign_id`) to the tables' (`ad_account_id`, `cid`) in that one space.

  defp normalize_campaign_keys(attrs) do
    rename(attrs, "account_id", "ad_account_id")
  end

  defp normalize_ad_keys(attrs) do
    attrs
    |> rename("campaign_id", "cid")
    # the enum casts atoms, not the strings a JSON body carries; the list is
    # explicit atoms because ~w() would produce strings and match themselves
    |> atomize("cost_model", [:cpm, :cpc, :cpa, :ocpm])
  end

  defp stringify_keys(attrs) when is_map(attrs) do
    Map.new(attrs, fn
      {key, value} when is_atom(key) -> {Atom.to_string(key), value}
      {key, value} -> {key, value}
    end)
  end

  defp rename(attrs, from, to) do
    case Map.pop(attrs, from) do
      {nil, rest} -> rest
      {value, rest} -> Map.put(rest, to, value)
    end
  end

  # The tenant comes from the token, never the body: a body-supplied adp_id is
  # overwritten rather than trusted.
  defp put_tenant(attrs, key, adp_id) do
    attrs |> Map.delete(Atom.to_string(key)) |> Map.put(Atom.to_string(key), adp_id)
  end

  defp fetch(map, key) when is_map(map) do
    case Map.fetch(map, key) do
      {:ok, value} -> value
      :error -> Map.get(map, to_string(key))
    end
  end
end
