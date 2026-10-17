# Creative formats, audience categories, and OCPM — Plan

Status: **6A, 6B and 6C implemented.** Creative formats, audience categories and
OCPM are built and tested. The two OCPM decisions were resolved as
[**A / A**](#ocpm-decision-detail) and the build follows them.

| Capability | Today | Target | Status |
|---|---|---|---|
| Creative | `creative_spec` is an untyped map; only `keywords` / `categories` are interpreted | a typed `format` per creative, per-format required keys and rendering | **done** (6A) |
| Audience | three functions — `male`, `female`, `age_between` — over two columns | the stored attributes (`location`, `language`, `device_type`, `os`, `browser`) plus first-party segment membership | **done** (6B) |
| Pricing | `cpm`, `cpc`, `cpa`; `ocpm` exists in the enum but is priced by nothing | `ocpm`: a conversion-optimized impression bid | **done** (6C) |

### 6A + 6B: what was built

| Addition | Purpose |
|---|---|
| `Mora.Fields.Enums.CreativeFormat` | `image` / `native` / `video` / `html`; the `format` column defaults to `image` so pre-existing rows stay valid |
| `Mora.Creative.Format` | the per-format contract (required keys, a one-of group for video/html) read by validation, rendering, and the form |
| `Render.creative/1` | now `Format.render/2`: recall terms stripped, format made explicit, unknown keys preserved |
| Creative form | a format selector drives which spec fields are shown; unknown keys still survive a round trip |
| `Mora.Repo.AdUserSegment` + migration | first-party segment membership, `(adp_id, user_id, segment_id)`, optional expiry |
| `AudienceUserContext` | generic `attribute_is` / `attribute_in` / `location_within` predicates over the whole targetable row, plus `in_segment`; `validate/1` checks function and attribute names |
| `mix mora.segment` | add/remove memberships, idempotent, tenant-scoped |
| Audience builder | device / OS / browser selects, language and segment inputs, with the JSON escape hatch unchanged |

Verified: `mix test` 464 tests, `mix credo --strict` clean, format clean.

### 6C: what was built

| Addition | Purpose |
|---|---|
| `:ocpm` end to end | `@cost_biases`, `AdsProjector.cost_bias/1`, `Contract.normalize_bidding/1`, `Auction.normalize_bids/1`, `Planner.plan/1`, `AdCostModel` |
| `Context.genfn_bid(:ocpm, bid)` | delegates to the CPA conversion — the bid is a target cost per action |
| `Measurement.Ad.kind_for(:ocpm)` | `:impression`, so pacing's anchor is an observed impression price (decision 3, A) |
| Campaign validation | `:ocpm` allowed; a paced ocpm bid refused; a conversion campaign required |
| `ad_spend_ledger.event_id` + unique `(adp_id, event_id)` | makes a zero-amount action row idempotent on a Kafka redelivery |
| `Budget.record_action/1` + consumer `type == 2` branch | realized cost per action is answerable from Postgres, not only from ClickHouse (decision 4, A) |
| Manager + ad form | OCPM in the cost-model select and schema; the fixed-bid field reads as a target per action |

`Mora.Manager.Report` already discriminated on `kind`, so realized CPA needed no change
— recording the action row is what turned it on. A paced ocpm ad is deliberately
refused: pacing's anchor is an observed impression price, the wrong unit for a
per-action target, so a paced path needs its own anchor design before it is allowed.

Grounding: [architecture.md](architecture.md) for the pipeline,
[ads-manager-plan.md](ads-manager-plan.md) for the manager surface this extends, and
[roadmap.md](roadmap.md) for why the ML phase (which a "real" OCPM wants) is deferred.

---

## Where each capability meets the code

| Fact | Consequence |
|---|---|
| `Mora.Recall.AdsProjector.to_document/3` copies `creative_spec` and the campaign's `audience_target` verbatim into the index | format and new targeting functions must be projected, or recall and the serving filter cannot see them |
| `Mora.Recall.GeneralAdsIndex.mappings/0` maps `keywords` (text) and `categories` (keyword) explicitly; object fields are `enabled: false` | a new *filterable* field (format, slot format) needs a real mapping entry; a display-only field does not |
| `Mora.Recall.AudienceFilter.qualify_one/4` evaluates `audience_target` at serve time, reading `ad_users` through `Mora.Recall.AudienceUserContext` | new targeting is a user-context change, not a recall change — unless it becomes a segment join worth pushing into the index |
| `Mora.Auction.Context.genfn_bid/2` already converts a `cpc` / `cpa` bid into an eCPM using CTR/CVR from Redis | OCPM's conversion machinery exists; what is missing is the `:ocpm` branch and the billing-kind decision |
| `Mora.Measurement.Ad.kind_for/1` maps `:cpa → :action`, everything else `→ :impression` | `:ocpm` must map to `:impression` (billed per impression), which is exactly what distinguishes it from CPA |
| `Mora.Signal.Consumer.apply_event/2` commits budget only on `type == 0` (impression) | realized action counts are **not** in Postgres today; OCPM reporting needs a decision here |
| `Mora.Campaigns` validates every map column at write time | each capability adds a write-time rule, not just a serve-time one |
| `MoraWeb.Manager.CampaignLive`'s audience builder models exactly the current three functions | adding functions without the builder leaves operators in the raw-JSON editor |

---

## Phase 6A — Creative formats

### Decision 6A.1: format is a closed enum, the spec stays an open map

Add `format` to `ad_creative` (a `Mora.Fields.Enums.CreativeFormat`), **not** a
separate table and **not** a nested union in `creative_spec`. The spec stays free-form
so unknown keys survive a round trip (the manager already guarantees this); the format
says which keys are *required* and how to render.

Initial set, smallest useful:

| Format | Required spec keys | Notes |
|---|---|---|
| `image` | `image` | the current, implicit case; `width` / `height` optional |
| `native` | `headline`, `body` | `image`, `icon`, `cta`, `sponsor` optional |
| `video` | `video_url` or `vast_tag` | `poster`, `duration` optional |
| `html` | `html` or `tag_url` | third-party / HTML5; the highest-risk format, gate it last |

`format` defaults to `image` and is backfilled, so existing rows and `mix
mora.index_ads` keep working.

### Decision 6A.2: one format registry drives validation, rendering, and the form

A new `Mora.Creative.Format` module holds the per-format contract: required keys,
optional keys, and a `render/1`. `Mora.Render.creative/1` becomes
`Format.render(creative)`, so the response shape is format-specific rather than
"strip the recall terms and dump the map". `Campaigns.validate_creative_spec/1` asks
the same registry, and the manager form reads it to decide which fields to show. One
source of truth, three consumers — the alternative (rules in three places) is how the
form and the validator drift.

### Decision 6A.3: slot↔format matching is a separate, second slice

A format that no slot can display is a creative that should never win. Today slots are
opaque strings, so there is nothing to match against. Two slices:

- **6A (this phase): descriptive format only.** Typed spec, validation, rendering. A
  video ad can still win a banner slot; the publisher's SDK rejects the wrong format.
  Strictly better than today, and low blast radius.
- **6A.2 (follow-up): format-aware eligibility.** `placement` declares accepted
  formats / sizes, the serve request's `slots` may carry a format, the projector
  writes a `formats` keyword field, and recall filters `must: {terms: {formats: [...]}}`.
  This is the correctness close; it touches the request schema, recall, mapping, and
  the manager, so it is sequenced after 6A proves the format axis is right.

### 6A tasks

| # | Task | Files |
|---|---|---|
| 6A.1 | `CreativeFormat` enum; `format` column + backfill migration; changeset casts it | `lib/data/fields/enums.ex`, `lib/data/repo/ad_creative.ex`, `priv/repo/migrations/*` |
| 6A.2 | `Mora.Creative.Format` registry: required/optional keys per format, `render/1`, `validate/2` | new `lib/creative/format.ex` |
| 6A.3 | Per-format write-time validation in `Campaigns.validate_creative_spec/1`; keep the map-preservation behaviour | `lib/campaigns.ex` |
| 6A.4 | `Render.creative/1` delegates to the registry; response carries `format` | `lib/render.ex` |
| 6A.5 | Project `format` into the index; add a `format` keyword mapping now (needed by 6A.2 anyway) | `lib/recall/ads_projector.ex`, `lib/recall/general_ads_index.ex` |
| 6A.6 | Manager API: `format` on the Creative schemas; creatives controller passes it through | `lib/mora_api/controllers/manager_schemas.ex`, `.../creatives.ex` |
| 6A.7 | Creative form: format selector + format-specific fields from the registry; unknown keys still preserved | `lib/mora_web/live/manager/creative_form_live.ex` + template |
| 6A.8 | Seeds + test-drive: seed one creative per format; the funnel shows format where relevant | `priv/repo/seeds.exs`, `lib/test_drive.ex` |
| 6A.9 | Tests: registry unit, validation per format, render per format, a real-stack create→project→recall per format | `test/creative_format_test.exs`, existing manager/recall tests |
| 6A.10 | (6A.2) placement/slot formats + recall `terms` filter | request schema, `QueryBuilder`, mapping, manager |

---

## Phase 6B — Audience categories

Two distinct things are both called "audience": targeting on **stored attributes**
(device, geo, language) and targeting on **derived/assigned categories** (segments,
interests, in-market). The first is mostly plumbing over columns that already exist;
the second needs a new table and an ingestion story. Ship the first, then the second.

### Decision 6B.1: a generic attribute function family, not one function per value

The current `user_fns/0` maps a function name to the columns it needs, and the columns
are compiled into the SQL `select`. Adding `device_is_ios`, `device_is_android`,
`browser_is_*` … explodes combinatorially and makes the builder bigger than the data.

Instead, add a small family of predicates that take the attribute **as an argument**:

```json
{"and": [
  ["attribute_is",  ["device_type", "mobile"]],
  ["attribute_in",  ["os", ["ios", "android"]]],
  ["location_within", ["US-CA"]]
]}
```

Because `ad_users` is one row with a fixed, small column set, `gen_context/5` selects
**all** targetable columns once and evaluates any attribute predicate against that
map — dropping the static `compile_fn_attrs` minimization, which the columns are now
too few to justify. This is the key simplification: generic predicates want the whole
row, and the whole row is cheap.

### Decision 6B.2: `location` stays a string with a code convention, for now

`location` is a single string. Rather than a geo hierarchy table in this phase, treat it
as a hierarchical code (`US`, `US-CA`, `US-CA-SF`) and implement `location_within` as a
prefix match. It is honest about what the data supports, and a normalized
`ad_user_location` table can replace it later without changing the expression language.

### Decision 6B.3: segments are a separate table with an explicit ingestion path

"Audience categories" in the ad-platform sense — interest, in-market, customer list —
are memberships, not columns. Add:

- `ad_user_segment(adp_id, user_id, segment_id, expires_at?)`, primary key
  `(adp_id, user_id, segment_id)`, index on `(adp_id, segment_id)`.
- `segment` as an opaque string. A registry table is deferred until there is something
  to put in it; the membership table works with free ids today.
- `["in_segment", ["segment_id"]]` resolves against the user's membership set.
- Ingestion is explicit and narrow: a tenant-scoped `mix mora.segment upsert` task (or a
  manager endpoint) that takes `(segment_id, [user_id])`. Event-derived / behavioral
  segments are a follow-up, because they need the pixel path to write them and that is
  a different phase.

### Decision 6B.4: session targeting stays stubbed, deliberately

`query_session_data/3` returns `{:ok, %{}}` and there is still no session store. This
plan does **not** invent one; a function that reads a store that does not exist is the
B5 trap this repo already documented. Session targeting is out until there is a session
store to read.

### 6B tasks

| # | Task | Files |
|---|---|---|
| 6B.1 | Generic attribute predicates (`attribute_is`, `attribute_in`, `location_within`); select the whole targetable row | `lib/recall/audience_user_context.ex` |
| 6B.2 | Declare the targetable attribute set in one place; validation rejects an unknown attribute name (mirroring the unknown-function check) | `lib/campaigns.ex`, `lib/recall/audience_user_context.ex` |
| 6B.3 | `ad_user_segment` table + repo module + migration; `in_segment` predicate loads the user's set | `priv/repo/migrations/*`, `lib/data/repo/ad_user_segment.ex`, audience context |
| 6B.4 | Ingestion: `mix mora.segment upsert --segment S --users-file F` (tenant-scoped, idempotent) | new `lib/mix/tasks/mora.segment.ex` |
| 6B.5 | Mappings: decide whether segment ids are pushed into the index as a keyword field (`segments`) and filtered at recall, or resolved in Elixir. Start in Elixir (simpler, matches `AudienceFilter`); push to the index only if recall yield demands it | `ads_projector.ex`, `general_ads_index.ex` |
| 6B.6 | Audience builder: device / OS / browser / language selects + a segment picker; expressions it cannot model stay in the JSON editor (the existing contract) | `lib/mora_web/live/manager/campaign_live.ex` + template |
| 6B.7 | Test-drive profile: expose the new attributes and a segment, so the funnel can explain a drop | `lib/test_drive.ex`, `test_drive_live` |
| 6B.8 | Tests: predicate unit tests, an attribute the user lacks fails closed, unknown attribute refused at write time, segment membership add/remove | `test/recall/audience_user_context_test.exs`, `test/campaigns_test.exs` |
| 6B.9 | **Consent / privacy note** — see Risks | `docs/` |

---

## Phase 6C — OCPM pricing

### Decision 6C.1: OCPM is a conversion-optimized *impression* bid

Define it precisely, because the name is overloaded:

- **Bid input** — a target cost per action (and, optionally, an action value), exactly
  the input CPA takes.
- **eCPM conversion** — the same `ctr` / `cvr` machinery `:cpa` already uses in
  `Mora.Auction.Context.genfn_bid/2`, so OCPM and CPA rank against each other correctly.
- **Billing event** — **impression**, like CPM. `Mora.Measurement.Ad.kind_for(:ocpm)`
  returns `:impression`; that single line is the difference between OCPM and CPA.
- **Optimization** — the `ctr` / `cvr` fed to the conversion come from the CTR/CVR
  feedback loop (ClickHouse → Redis). There is no ML model; the observed rates are the
  predictor, which is what the deferred ML phase would replace.

This is the Facebook-style OCPM: the advertiser is charged per thousand impressions,
but what they bid is a cost per action and the system spends it where the action is
most likely.

### Decision 6C.2: the ledger records actions, at zero amount, or OCPM is unmeasurable

Today the consumer commits budget only on `type == 0`. Clicks and actions are written
to ClickHouse but never to Postgres, so *realized* CPA / cost-per-action can only be
read from the eventually-consistent analytics copy. For OCPM that is the number the
advertiser bought.

Decision: on an action event (`type == 2`), write an `ad_spend_ledger` row with
`kind: :action` and `amount_micros: 0` (the impression was already charged), in the
same transaction. Then `Mora.Manager.Report` computes realized CPA from Postgres — the
authoritative store — and OCPM's headline metric is exactly consistent with the budget.
No new charge path, no double-billing; the row is a counter with a ledger key.

### 6C tasks

| # | Task | Files |
|---|---|---|
| 6C.1 | `:ocpm` accepted end to end: `@cost_biases`, projector `cost_bias/1` and `bidding/1`, `Contract` projection, `normalize_bids/1`, planner clauses (fixed + paced) | `lib/auction/contract.ex`, `lib/auction/auction.ex`, `lib/bidding/planner.ex`, `lib/recall/ads_projector.ex` |
| 6C.2 | `Context.genfn_bid(:ocpm, bid)` — same conversion as `:cpa`, documented as billed-per-impression | `lib/auction/context.ex` |
| 6C.3 | `Measurement.Ad.kind_for(:ocpm) → :impression`; verify pacing reads the impression ledger for the base bid | `lib/measurement/ad.ex` |
| 6C.4 | `Campaigns`: allow `:ocpm` in `@cost_models`; validate the target-cost shape; require `objective == "conversion"` for OCPM | `lib/campaigns.ex` |
| 6C.5 | Ledger: zero-amount `:action` rows on action events | `lib/signal/consumer.ex` |
| 6C.6 | Reporting: realized CPA / action counts per campaign and ad from the ledger | `lib/manager/report.ex` |
| 6C.7 | Manager API + ad form: OCPM in the cost-model select; target-cost field; the bid-shape help text says what is billed | `manager_schemas.ex`, `ad_form_live.ex` + template |
| 6C.8 | Tests: conversion unit (OCPM ≈ CPA math, different billing kind), `kind_for`, an OCPM ad runs the real auction, report includes realized CPA, a retried action does not double-count | `test/auction/*`, `test/manager/report_test.exs`, `test/signal/consumer_test.exs` |
| 6C.9 | **Review the existing cpc/cpa conversion direction** while adding the third conversion — `genfn_cpc_to_cpm` is `value / ctr`, not `value * ctr`; confirm against a worked example before extending it | `lib/auction/bid_calculator.ex` |

---

## OCPM decision detail

Two decisions were left open in the plan; both were resolved as **A** and 6C was
built to match. The reasoning is kept here because it is why the implementation looks
the way it does.

### Decision 3 — where a paced OCPM ad's base bid comes from

**What the code does today.** `Mora.Bidding.Pacing.compute/1` calls
`Mora.Measurement.Ad.query_current_bid(ad_ad_id, cost_basis)`, which reads the *most
recent `ad_spend_ledger` row of a kind* and returns its amount:

```elixir
# lib/measurement/ad.ex
Repo.one(from l in AdSpendLedger,
  where: l.ad_ad_id == ^ad_ad_id and l.kind == ^kind,
  order_by: [desc: l.occurred_at], limit: 1, select: l.amount_micros)
```

`kind_for/1` maps `:cpc`/`:cpm` to `:impression` and `:cpa` to `:action`. So the base
is *the price actually paid last time*, not the bid the advertiser configured.

**The question.** OCPM's configuration is a **target cost per action** (e.g. "$20 per
signup"). The bid that actually competes is that target converted through observed
CTR/CVR — a *derived* impression price, not the target. Which of these should feed
the paced multiplier's base?

| Option | Base bid | Consequence |
|---|---|---|
| **A. Impression price (recommended)** | last `:impression` ledger amount | `kind_for(:ocpm) = :impression`, so the base is what was last paid per impression. The target cost lives only in `Context.genfn_bid/2`. Pacing then scales a real, observed price. Requires no new ledger kind. |
| B. Target cost per action | the stored `budget` map | the multiplier scales the *target*, then the result is converted to eCPM — a target times a pacing factor times a rate; three moving parts, and the ledger never records the target so it must be read from Postgres config each serve. |
| C. New `:ocpm` ledger kind | last `:ocpm` amount | a third spend kind for one cost model; `sum_spend` and every report query must learn it, and it duplicates what `:impression` already holds. |

**Recommendation: A.** It reuses the existing kind mapping, keeps `query_spent` (which
sums impression spend) as the pacing denominator unchanged, and matches what CPM/CPC
already do. The design consequence is that `Context.genfn_bid(:ocpm, bid)` must be
given the target through the `bidding` document, exactly as `:cpa` is today, and the
conversion is the same `value / ctr / cvr` shape.

**How it is enforced.** A paced ocpm ad is refused at write time (`Mora.Campaigns`),
so `kind_for(:ocpm)` is not reached by the serving path today. It is the mapping a
future paced path must use, recorded here so it is not reinvented as `:action` "for
symmetry with cpa".

### Decision 4 — recording action events without growing the ledger without bound

**What the code does today.** `Mora.Signal.Consumer.apply_event/2` commits budget only
for `type == 0` (impression). Clicks (`1`) and actions (`2`) are written to ClickHouse
only. So realized CPA can only be read from the eventually-consistent analytics copy.

**The question.** OCPM's headline number is realized cost per action. Do we write an
action row to Postgres, and if so, at what cost?

| Option | Written on action | Consequence |
|---|---|---|
| **A. Zero-amount `:action` row (recommended)** | `ad_spend_ledger` row, `amount_micros: 0`, `kind: :action` | realized CPA is computed from the authoritative store; `Mora.Manager.Report` already discriminates on `kind`, so the rate is `spend / action_count` with no new query shape. The row is a counter that happens to share the ledger's key. |
| B. Move the impression charge to the action | a full-amount `:action` row; release the impression hold | true CPA billing, but it changes when money is committed for *every* model and reintroduces an unbounded hold window (the hold must survive until the action, which may be days later). Out of scope for OCPM, which is billed on impression by definition. |
| C. Read actions from ClickHouse | nothing | no Postgres growth, but the number is `consistent: false`, the 180-day TTL truncates old campaigns, and a pixel-side outage under-reports the money metric. Contradicts D2. |

**Recommendation: A.** The cost is one narrow row per action. The size question is
concrete: at 10 impressions per action and 100M impressions/day, that is 10M rows/day
of roughly `40 + id + 3 strings` bytes. Before enabling OCPM broadly, either (a) roll
action counts into a daily table the way `ad_spend_daily` already rolls spend, or (b)
let the existing ledger retention policy cover them. The plan's preference is (a),
because the rollup pattern exists and reuses `mix mora.rebuild_rollup`'s shape.

**Covered by a test.** `test/signal/consumer_test.exs` fires an action twice on the
same Kafka offset and asserts exactly one zero-amount row.

---

## Sequencing

```
6A  creative formats ──► 6A.2 slot↔format matching
6B  audience categories ──────────────────────────┐
6C  OCPM pricing ◄── (needs the ctr/cvr loop, not 6B)
```

- **6A first.** Lowest risk, no auction change, and it is the prerequisite for
  slot↔format eligibility.
- **6B is independent** of 6A and 6C and can proceed in parallel.
- **6C last**, because it should be built on a conversion path that has been reviewed
  (6C.9) and it is the one that can move money. Do not ship 6C before 6A's validation
  work has settled the `Campaigns` validation surface it extends.

All three assume the manager keeps its guarantee: **an expression or creative the
structured form cannot represent is never silently reshaped** — it opens in, and stays
in, the raw editor.

---

## Risks and open questions

| Risk / question | Note |
|---|---|
| **Consent and privacy (6B)** | Targeting on device, location, language, and segment membership is regulated personalization in most jurisdictions. This plan adds the *mechanism*; the consent basis, retention, and per-attribute enable/disable are a product decision that should be made before 6B ships, not after. |
| **OCPM base-bid source (6C)** | Pacing's `query_current_bid/2` reads the last ledger entry of a kind to seed the paced bid. Confirm the impression-kind row is the right base for a paced OCPM ad — if not, the target cost must come from the stored `budget` map instead. Decide in 6C.3, with a test. |
| **Format matching gap (6A vs 6A.2)** | Between 6A and 6A.2 the system can serve a valid-but-wrong format. That is acceptable only if the publisher SDK rejects it; state the assumption explicitly so it is not forgotten. |
| **Segment recall cost (6B.5)** | Resolving segments in Elixir is one lookup per candidate; pushing them to OpenSearch is one mapping change but a projection + reindex. Start in Elixir and move only with evidence. |
| **Action rows grow the ledger (6C.2)** | A zero-amount row per action is small but unbounded; it rides the existing 180-day ClickHouse TTL only in the analytics copy, not in Postgres. Size it against action volume before enabling broadly. |
| **`objective` semantics (6C)** | `objective` is `reach` / `conversion` and is currently descriptive. OCPM makes it load-bearing; decide whether the encoder should enforce the pairing or only the manager validation does. |

---

## Testing philosophy (all three)

The repo's worst bugs came from untested plumbing (recall paging, the feedback query
that failed silently). Each phase therefore ends with a **real-stack** test, not a
unit-mocked one:

- 6A: create a creative per format through the manager API, project it, recall it, and
  assert the served response shape.
- 6B: upsert a user, set an audience target using an attribute *and* a segment, and
  assert the ad is recalled only for the matching user.
- 6C: run the real auction with an OCPM ad and a CPM competitor, then fire impression
  and action events and assert the billed amount and the realized CPA in the ledger.
