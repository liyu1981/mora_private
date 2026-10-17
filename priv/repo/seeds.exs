# Seed data for local development.
#
#     mix run priv/repo/seeds.exs
#     mix mora.index_ads        # project these ads into OpenSearch
#
# Idempotent: re-running updates the same rows rather than duplicating them.

import Ecto.Query

alias Mora.Repo
alias Mora.Repo.AdAccount
alias Mora.Repo.AdAd
alias Mora.Repo.AdCampaign
alias Mora.Repo.AdCreative
alias Mora.Repo.AdPublisher
alias Mora.Repo.AdUser

from_iso = "2024-01-01T00:00:00Z"
to_iso = "2030-12-31T23:59:59Z"

# Upsert by primary key. Uses Ecto.Changeset.change/2 so the table-specific changesets
# (and their validations) do not get in the way of re-seeding.
# Every table here has a single-column primary key, so Repo.get/2 is enough.
upsert = fn schema, pk_field, pk_value, attrs ->
  attrs = Map.put(attrs, pk_field, pk_value)

  case Repo.get(schema, pk_value) do
    nil -> Repo.insert!(Ecto.Changeset.change(struct(schema, %{}), attrs))
    row -> row |> Ecto.Changeset.change(attrs) |> Repo.update!()
  end
end

IO.puts("Seeding Mora development data...")

# --- publisher -----------------------------------------------------------------

adp_id = "adp_dev"

upsert.(AdPublisher, :adp_id, adp_id, %{
  name: "Dev Publisher",
  description: "Local development publisher",
  enabled: true
})

IO.puts("  publisher  #{adp_id}")

# --- account -------------------------------------------------------------------

account_id = "acct_dev"

upsert.(AdAccount, :ad_account_id, account_id, %{
  adp_id: adp_id,
  name: "Dev Account",
  status: 0,
  currency: "USD",
  timezone: "UTC"
})

IO.puts("  account    #{account_id}")

# --- campaigns -----------------------------------------------------------------
# Two campaigns, so recall can be exercised against more than one ad and a real
# auction can pick a winner.

campaigns = [
  %{
    id: "camp_iphone",
    name: "iPhone reach",
    objective: "reach",
    placement: %{"slot_id" => "slot1", "slot_ids" => ["slot1", "slot2"]},
    audience_target: %{}
  },
  %{
    id: "camp_washer",
    name: "Washer conversion",
    objective: "conversion",
    placement: %{"slot_id" => "slot2"},
    audience_target: %{"and" => [["male", []], ["age_between", [18, 35]]]}
  }
]

for c <- campaigns do
  upsert.(AdCampaign, :ad_campaign_id, c.id, %{
    adp_id: adp_id,
    ad_account_id: account_id,
    name: c.name,
    objective: c.objective,
    status: 0,
    placement: c.placement,
    audience_target: c.audience_target
  })
end

IO.puts("  campaigns  #{Enum.map_join(campaigns, ", ", & &1.id)}")

# --- creatives -----------------------------------------------------------------

creatives = [
  %{
    id: "cre_iphone_1",
    name: "iPhone banner",
    spec: %{
      "width" => 300,
      "height" => 250,
      "image" => "https://example.com/iphone-300x250.png",
      "headline" => "The latest iPhone",
      "body" => "Upgrade today.",
      "keywords" => ["iphone", "smartphone", "apple"],
      "categories" => ["electronics", "mobile"]
    }
  },
  %{
    id: "cre_iphone_2",
    name: "iPhone Pro banner",
    spec: %{
      "width" => 728,
      "height" => 90,
      "image" => "https://example.com/iphone-pro-728x90.png",
      "headline" => "iPhone Pro",
      "body" => "Now faster than ever.",
      "keywords" => ["iphone", "smartphone", "pro"],
      "categories" => ["electronics", "mobile"]
    }
  },
  %{
    id: "cre_washer_1",
    name: "Washer banner",
    spec: %{
      "width" => 300,
      "height" => 250,
      "image" => "https://example.com/washer-300x250.png",
      "headline" => "Front load, sorted",
      "body" => "Half price this week.",
      "keywords" => ["washer", "washing machine", "appliance"],
      "categories" => ["appliances", "home"]
    }
  }
]

for c <- creatives do
  upsert.(AdCreative, :ad_creative_id, c.id, %{
    adp_id: adp_id,
    ad_account_id: account_id,
    name: c.name,
    status: 0,
    format: 0,
    creative_spec: c.spec
  })
end

IO.puts("  creatives  #{Enum.map_join(creatives, ", ", & &1.id)}")

# --- ads -----------------------------------------------------------------------
# One fixed-bid ad and one paced-budget ad, so both planner branches are exercised.
# cost_model is the Mora.Fields.Enums.AdCostModel enum: :cpm, :cpc, :cpa or :ocpm.

ads = [
  %{
    id: "ad_iphone_1",
    cid: "camp_iphone",
    creative_id: "cre_iphone_1",
    cost_model: :cpm,
    landing_spec: %{"url" => "https://example.com/iphone"},
    budget: %{"bid" => 2.5, "cost_model" => "cpm"},
    schedule: %{"from" => from_iso, "to" => to_iso}
  },
  %{
    id: "ad_iphone_2",
    cid: "camp_iphone",
    creative_id: "cre_iphone_2",
    cost_model: :cpm,
    landing_spec: %{"url" => "https://example.com/iphone-pro"},
    budget: %{"bid" => 5.0, "cost_model" => "cpm"},
    schedule: %{"from" => from_iso, "to" => to_iso}
  },
  %{
    id: "ad_iphone_3",
    cid: "camp_iphone",
    creative_id: "cre_iphone_1",
    cost_model: :cpm,
    landing_spec: %{"url" => "https://example.com/iphone-mini"},
    budget: %{"bid" => 1.0, "cost_model" => "cpm"},
    schedule: %{"from" => from_iso, "to" => to_iso}
  },
  %{
    id: "ad_washer_1",
    cid: "camp_washer",
    creative_id: "cre_washer_1",
    cost_model: :cpa,
    landing_spec: %{"url" => "https://example.com/washer"},
    budget: %{"amount" => 500.0, "start_at" => from_iso, "end_at" => to_iso, "cost_model" => "cpa"},
    schedule: %{"from" => from_iso, "to" => to_iso}
  }
]

for a <- ads do
  upsert.(AdAd, :ad_ad_id, a.id, %{
    adp_id: adp_id,
    cid: a.cid,
    creative_id: a.creative_id,
    status: 0,
    cost_model: a.cost_model,
    landing_spec: a.landing_spec,
    budget: a.budget,
    schedule: a.schedule
  })
end

IO.puts("  ads        #{Enum.map_join(ads, ", ", & &1.id)}")

# --- users ---------------------------------------------------------------------
# age_min/age_max are a range bucket, which is what Mora.Recall.AudienceUserContext
# reads — the previous code expected a single "age" column that does not exist.

users = [
  %{user_id: "user_male_20", age_min: 18, age_max: 24, gender: "male"},
  %{user_id: "user_female_40", age_min: 40, age_max: 49, gender: "female"}
]

for u <- users do
  attrs = u |> Map.put(:adp_id, adp_id)

  # ad_users has a composite primary key of (adp_id, user_id)
  case Repo.one(from(usr in AdUser, where: usr.adp_id == ^adp_id and usr.user_id == ^u.user_id)) do
    nil -> Repo.insert!(Ecto.Changeset.change(%AdUser{}, attrs))
    row -> row |> Ecto.Changeset.change(attrs) |> Repo.update!()
  end
end

IO.puts("  users      #{Enum.map_join(users, ", ", & &1.user_id)}")

# --- budgets -------------------------------------------------------------------
# Budget control is opt-in per ad: an ad with no cap row is not budget controlled.
# These are daily caps in currency units; Mora.Budget stores them as integer micros.

budgets = [
  %{ad_ad_id: "ad_iphone_1", cap_amount: 100.0},
  %{ad_ad_id: "ad_iphone_2", cap_amount: 100.0},
  %{ad_ad_id: "ad_iphone_3", cap_amount: 100.0},
  %{ad_ad_id: "ad_washer_1", cap_amount: 50.0}
]

alias Mora.Budget

for b <- budgets do
  {:ok, _} =
    Budget.set_cap(%{
      ad_ad_id: b.ad_ad_id,
      adp_id: adp_id,
      cap_amount: b.cap_amount,
      currency: "USD",
      # re-seeding starts the local ledger over
      reset: true
    })
end

IO.puts("  budgets    #{Enum.map_join(budgets, ", ", &"#{&1.ad_ad_id}=#{&1.cap_amount}")}")

IO.puts("\n✅ Seed complete. Next: mix mora.bootstrap && mix mora.index_ads")
