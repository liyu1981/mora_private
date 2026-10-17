defmodule Mora.ManagerHardeningTest do
  @moduledoc """
  The M3 hardening layer: token scopes, the audit trail, and idempotent creates.

  These are the controls that turn the manager from "any valid token can do
  anything" into a scoped, attributable, retry-safe surface:

    * **Scopes** — a serving token (the kind that sits in a publisher's config)
      must not be able to raise a budget cap. A token without a scope claim is
      serve-only, so a leaked old token gains no new privilege.
    * **Audit** — every mutation records who changed what, in the same
      transaction: a change that cannot be attributed must not apply.
    * **Idempotency** — a retried create with an `Idempotency-Key` replays the
      first response instead of double-creating.
  """

  use Mora.DataCase, async: true

  alias Mora.Audit
  alias Mora.Campaigns
  alias Mora.Repo
  alias Mora.Repo.AdPublisher
  alias Mora.TestIndexer
  alias MoraApi.Common.ApiToken

  @adp "adp_hardening"

  setup do
    TestIndexer.mode(:noop)

    {:ok, _} =
      %AdPublisher{}
      |> AdPublisher.changeset(%{adp_id: @adp, name: @adp, enabled: true})
      |> Repo.insert()

    {:ok, account} =
      Campaigns.create_account(@adp, %{name: "Hardening account", currency: "USD"},
        actor: "api:test"
      )

    {:ok, account: account}
  end

  describe "token scopes" do
    test "a token without a scope claim is serve-only" do
      # build_token with no scope: the claim is absent, so granted_scopes falls
      # back to serve — the least privilege, not the legacy privilege
      token =
        ApiToken.build_token(%{
          adp_id: "x",
          source_id: "s",
          type: "test",
          exp: future()
        })

      {:ok, claims} = ApiToken.validate_token(token)

      assert ApiToken.granted_scopes(claims) == ["serve"]
      refute ApiToken.has_scope?(claims, "manage")
      assert ApiToken.has_scope?(claims, "serve")
    end

    test "admin implies every scope; manage does not imply serve" do
      admin = %{"scope" => "admin"}
      manage = %{"scope" => "manage"}

      assert ApiToken.has_scope?(admin, "serve")
      assert ApiToken.has_scope?(admin, "manage")
      assert ApiToken.has_scope?(manage, "manage")
      refute ApiToken.has_scope?(manage, "serve")
    end

    test "a dev token defaults to admin so a local credential drives the whole API" do
      token = ApiToken.build_dev_token(%{adp_id: "x", source_id: "s"})
      {:ok, claims} = ApiToken.validate_token(token)

      assert ApiToken.has_scope?(claims, "manage")
    end

    test "a production token defaults to serve: manage must be minted deliberately" do
      token = ApiToken.build_production_token(%{adp_id: "x", source_id: "s"})
      {:ok, claims} = ApiToken.validate_token(token)

      refute ApiToken.has_scope?(claims, "manage")
    end

    test "minting an unknown scope raises rather than producing a silently-scopeless token" do
      assert_raise ArgumentError, ~r/unknown scope/, fn ->
        ApiToken.build_dev_token(%{
          adp_id: "x",
          source_id: "s",
          scope: "superuser"
        })
      end
    end

    defp future, do: DateTime.utc_now() |> DateTime.add(86_400) |> DateTime.to_unix()
  end

  describe "audit trail" do
    test "a create is audited with its actor and new values", %{account: account} do
      [entry | _rest] = Audit.list(@adp)

      assert entry.entity_type == "account"
      assert entry.entity_id == account.ad_account_id
      assert entry.action == "create"
      assert entry.actor == "api:test"
      assert entry.changes["name"] == "Hardening account"
    end

    test "an update is audited as a diff of what moved", %{account: account} do
      {:ok, _} =
        Campaigns.update_account(@adp, account.ad_account_id, %{name: "Renamed"},
          actor: "api:test"
        )

      entry = Enum.find(Audit.list(@adp), &(&1.action == "update"))

      assert entry.changes["name"] == ["Hardening account", "Renamed"]
    end

    test "a status verb is audited with the transition", %{account: account} do
      {:ok, campaign} =
        Campaigns.create_campaign(@adp, %{
          name: "Audited campaign",
          account_id: account.ad_account_id,
          placement: %{"slot_id" => "slot1"}
        })

      {:ok, _} =
        Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :pause, actor: "api:test")

      entry = Enum.find(Audit.list(@adp), &(&1.action == "pause"))
      assert entry.entity_type == "campaign"
      assert entry.changes["status"] == ["active", "inactive"]
    end

    test "a budget change is audited with the cap that moved", %{account: account} do
      {:ok, campaign} =
        Campaigns.create_campaign(@adp, %{
          name: "Budgeted campaign",
          account_id: account.ad_account_id,
          placement: %{"slot_id" => "slot1"}
        })

      {:ok, creative} =
        Campaigns.create_creative(@adp, %{
          name: "Budgeted creative",
          account_id: account.ad_account_id,
          creative_spec: %{"image" => "https://example.com/i.png"}
        })

      {:ok, ad} =
        Campaigns.create_ad(@adp, %{
          campaign_id: campaign.ad_campaign_id,
          creative_id: creative.ad_creative_id,
          cost_model: "cpm",
          landing_spec: %{"url" => "https://example.com"},
          budget: %{"bid" => 1.0},
          schedule: %{"from" => "2026-01-01T00:00:00Z", "to" => "2026-12-31T00:00:00Z"}
        })

      {:ok, _} =
        Campaigns.set_ad_budget(@adp, ad.ad_ad_id, %{cap_amount: 50.0}, actor: "api:test")

      entry = Enum.find(Audit.list(@adp), &(&1.action == "set_budget"))
      assert entry.entity_id == ad.ad_ad_id
      assert entry.changes["cap_micros"] == [nil, 50_000_000]
    end

    test "a failed mutation leaves no audit row for the refusal", %{account: account} do
      # archived is terminal; the resume is refused
      {:ok, campaign} =
        Campaigns.create_campaign(@adp, %{
          name: "Doomed campaign",
          account_id: account.ad_account_id,
          placement: %{"slot_id" => "slot1"}
        })

      {:ok, _} = Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :archive)

      assert {:error, :invalid_transition} =
               Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :resume)

      actions =
        @adp
        |> Audit.list(%{entity_type: "campaign", entity_id: campaign.ad_campaign_id})
        |> Enum.map(& &1.action)

      # the refused verb is not recorded; the archive that succeeded is
      refute "resume" in actions
      assert "archive" in actions
    end

    test "a projection failure rolls back the mutation and its audit row", %{account: account} do
      {:ok, campaign} =
        Campaigns.create_campaign(@adp, %{
          name: "Index-guarded campaign",
          account_id: account.ad_account_id,
          placement: %{"slot_id" => "slot1"}
        })

      before_count = length(Audit.list(@adp))
      TestIndexer.mode(:fail)

      assert {:error, :index_failed} =
               Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :pause,
                 actor: "api:test"
               )

      # the pause did not apply, and neither did its audit row
      assert Campaigns.get_campaign(@adp, campaign.ad_campaign_id).status == :active
      assert length(Audit.list(@adp)) == before_count
    end

    test "the trail is tenant-scoped" do
      {:ok, _} =
        %AdPublisher{}
        |> AdPublisher.changeset(%{adp_id: "adp_hardening_other", name: "other", enabled: true})
        |> Repo.insert()

      {:ok, _} =
        Campaigns.create_account("adp_hardening_other", %{name: "Other account", currency: "USD"},
          actor: "api:other"
        )

      # the other tenant's rows are not in this tenant's trail
      assert Audit.list(@adp) |> Enum.all?(&(&1.adp_id == @adp))
      assert Audit.list("adp_hardening_other") |> Enum.all?(&(&1.adp_id == "adp_hardening_other"))
    end

    test "an entity's history can be narrowed to it", %{account: account} do
      {:ok, campaign} =
        Campaigns.create_campaign(@adp, %{
          name: "Narrowed campaign",
          account_id: account.ad_account_id,
          placement: %{"slot_id" => "slot1"}
        })

      {:ok, _} = Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :pause)
      {:ok, _} = Campaigns.set_campaign_status(@adp, campaign.ad_campaign_id, :resume)

      history =
        Audit.list(@adp, %{entity_type: "campaign", entity_id: campaign.ad_campaign_id})

      assert Enum.map(history, & &1.action) == ["resume", "pause", "create"]
      assert Enum.all?(history, &(&1.entity_id == campaign.ad_campaign_id))
    end
  end

  describe "audit diff" do
    test "only the fields that moved appear" do
      before = %{name: "a", status: :active, count: 1}
      after_update = %{name: "b", status: :active, count: 1}

      assert Audit.diff(before, after_update) == %{"name" => ["a", "b"]}
    end

    test "datetimes and atoms encode for JSONB" do
      naive = ~N[2026-01-01 00:00:00]

      changes = Audit.diff(%{at: naive, status: :active}, %{at: naive, status: :archived})

      assert changes == %{"status" => ["active", "archived"]}
    end
  end

  describe "audit list" do
    test "entries carry the actor, action and entity shape", %{account: account} do
      # the API consumers read these fields; pin the shape once
      assert [%{entity_type: "account", entity_id: id} = entry | _rest] = Audit.list(@adp)

      assert id == account.ad_account_id
      assert is_binary(entry.actor)
      assert is_binary(entry.action)
      assert is_map(entry.changes)
      assert %NaiveDateTime{} = entry.inserted_at
    end
  end
end
