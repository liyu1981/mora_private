# Mora — Roadmap to a Usable Ad Server

Phased plan resolving the gaps in [audit.md](audit.md). Phases are ordered by dependency;
each ships something demonstrable. ML / learned-ranking work is deferred (see
[Deferred](#deferred-ml-phase)).

**Legend:** 🔴 critical blocker · 🟠 correctness · 🟡 quality

---

## Architecture decisions

Two decisions are settled and are baked into the phases below.

### D1. Split the pixel and event path into its own service

`POST /api/event` is a fire-and-forget tracking endpoint: tiny payload, enormous volume,
no need for the ad-serving machinery, and synchronous ClickHouse writes on it will be
the first bottleneck. Today it shares a process, a release and a scaling profile with
the auction path, which is exactly wrong for both.

**Target shape** — convert the single `mix.exs` project into an **umbrella**:

```
apps/
├── mora_core/     # shared: SignalCxr schema, ApiToken/Vault, common config
├── mora/          # ad serving: recall → bid → auction → render
└── mora_pixel/    # event lifecycle: validate → Kafka → Broadway → ClickHouse
```

- `mora_pixel` **produces** to a Kafka topic (`mora.signal.cxr`) and returns the 1×1
  PNG immediately. It never writes to ClickHouse on the request path.
- `mora_pixel` also **consumes** that topic via Broadway and materialises
  ClickHouse aggregates, so one deployment owns the whole signal lifecycle.
- `mora` reads CTR/CVR back from Redis and drops its direct ClickHouse write path and
  its direct dependency on `Mora.Signal.Cxr` in the request path.

The pixel service scales and deploys independently of the auction, and a ClickHouse
outage degrades event lag instead of failing ad serving.

> **Why an umbrella rather than a separate repo:** `SignalCxr`, the CBOR/gzip/AES token
> format and the `adp_id` tenancy rules must stay byte-identical across the split. A
> shared `mora_core` app makes that a compile-time guarantee instead of a copy-paste
> convention. A separate repo reintroduces exactly the kind of drift that produced
> [B6](audit.md#b6-eventindex-bypasses-the-cxr-genserver-and-may-not-insert) and
> [B7](audit.md#b7-two-divergent-event-ingest-paths).

### D2. Postgres is the authoritative budget ledger

Budget enforcement needs transactional, strongly-consistent reads and writes. ClickHouse
is eventually-consistent MergeTree and is the wrong store for money.

- Postgres holds the **authoritative** spend ledger, reservation table and daily caps.
- ClickHouse receives a **copy** of the same events for analytics only and is **never**
  read for a budget decision.
- Writes originate from the `mora_pixel` consumer, so the ledger is fed by the same
  Kafka stream the analytics copy uses — one source of truth, two sinks.

---

## Phase 0: Unblock the pipeline

**Status: complete.** `POST /api/ad_serve` returns a rendered creative for seeded data,
end to end, verified over HTTP.

**Goal:** `POST /api/ad_serve` returns a real, correctly-shaped ad for seeded data.

| # | Task | Fixes |
|---|---|---|
| 1 | Thread `slots` through the auction. Add `slots` to the request maps in both `Mora.Auction.do_auction/1` and `AuctionServerWorker`. Normalize slot strings into `%{id: slot, ctr: ...}` at the Recall boundary. | [A1](audit.md#a1-slots-is-dropped-so-the-auction-raises-keyerror) |
| 2 | Define the ad/bid contract once — a canonical internal ad shape (new `lib/auction/contract.ex` or typed struct) plus a `Recall.to_bid_candidate/1` that maps an OpenSearch `_source` into it. Update `Planner.plan/1` to consume it, and add the missing `bid` / `budget` / `schedule` fields to the OpenSearch mapping. | [A2](audit.md#a2-plannerplan1-can-never-match-a-real-recalled-ad) |
| 3 | Fix `user_fns/0` to use `age_min` / `age_max` with a real `age_between` implementation; normalize gender strings to atoms. | [A3](audit.md#a3-audienceusercontextuser_fns0-references-a-nonexistent-column) |
| 4 | Add an idempotent bootstrap task `mix mora.bootstrap` seeding Redis with system CTR/CVR defaults and `recall_batch_size`. | [A4](audit.md#a4-redis-context-keys-are-never-seeded-so-the-first-cpc-or-cpa-bid-hard-raises) |
| 5 | Write real seeds (publisher → account → campaign → creative → ad → user) and a `mix mora.index_ads` task that loads them into OpenSearch. | [A6](audit.md#a6-nothing-populates-the-opensearch-index) (dev path) |
| 6 | Add a render layer: `Mora.Render.creative/1` producing impression/click URLs from `track_id` and the auction request id, plus a real response struct matching the OpenAPI schema. Delete the raw-pipeline dump. | [A7](audit.md#a7-the-ad-response-is-unusable-even-on-success) |
| 7 | Fix `Event.index` to generate `id` and route through a single ingest path. In-place for now; this code moves to `mora_pixel` in Phase 3. | [B6](audit.md#b6-eventindex-bypasses-the-cxr-genserver-and-may-not-insert), [B7](audit.md#b7-two-divergent-event-ingest-paths) |

**What was built**

| Addition | Purpose |
|---|---|
| `lib/auction/contract.ex` | Canonical ad shape; projects OpenSearch hits into what the planner matches, and turns stored `audience_target` / `bidding` / `placement` into the atom-keyed forms the Elixir stages expect |
| `lib/recall/ads_projector.ex` | Postgres ad rows → index documents (pure, tested) |
| `lib/recall/ads_indexer.ex` | Writes the index; the seam a CDC feed will replace |
| `lib/render.ex` | Winning bids → renderable creative, landing URL, signed tracking URLs |
| `lib/tracking.ex` | HMAC-SHA256 signing/verification for tracking pixels, which cannot send an auth header |
| `mix mora.bootstrap` | Seeds the Redis context; idempotent, `--force` to overwrite |
| `mix mora.index_ads` | Projects ads into the index |
| `priv/repo/seeds.exs` | Real publisher → account → campaign → creative → ad → user data |

**Exit criterion: met.** A seeded request returns a rendered creative with a working
impression URL, end to end, and firing that URL writes a row to ClickHouse.

Notes:
- The tracking pixel needed signed URLs: it is fired from an `<img src>`, so it
  cannot send an `Authorization` header, and putting the tenant's API token in a URL
  would leak it into logs and referrers. `Mora.Tracking` signs the publisher identity
  and `MoraApi.Plugs.Auth` verifies it, so a pixel is authenticated without a header
  and without a bearer token.
- `mix mora.index_ads` covers the development path. A change-data-capture feed is
  still needed for production (Phase 5).

---

## Phase 1: Correctness

*Estimated: 2–3 days*

**Status: complete.**

| # | Task | Fixes |
|---|---|---|
| 8 | Recall slots as `should` / `minimum_should_match: 1`, keeping `must` for adp_id / status / objective. | [B1](audit.md#b1-slot-filtering-is-and-not-or) |
| 9 | Replace `from`/`size` with `search_after` on a stable sort (`_score` + `ad_ad_id` tiebreaker), or a scroll/PIT. Add a hard result cap. | [B2](audit.md#b2-fromsize-pagination-without-sort-is-non-deterministic) |
| 10 | Fix the `AdCampaign` association module names; add real `AdAccount` / `AdCreative` changesets and a test that traverses the hierarchy. | [B3](audit.md#b3-adcampaign-schema-references-undefined-modules) |
| 11 | Apply slot weights in GSP/VCG: rank on `weight(slot) * ecpm`, pay `weight(slot) * second_price`, so position fairness is actually priced. | Dead `SlotWeightGenerator` |
| 12 | Deduplicate the dead paths — pick `Mora.Auction` **or** `AuctionServer` as the single entry point and delete the other. Remove the shadowed `qualify_one/3`; implement or delete `query_session_data`. | [B4](audit.md#b4-audiencefilterqualify_one4-has-a-shadowed-clause), [B5](audit.md#b5-query_session_data3-is-a-stub) |
| 13 | Add an ad-request id and an idempotency guard so a retried request cannot double-count. Feeds directly into Phase 2 reservations. | [B8](audit.md#b8-no-frequency-capping-no-dedup-no-per-user-limits) |
| 14 | Add a smoke test that runs the **real** pipeline against seeded Postgres + OpenSearch with no mocks — the gap that let A1/A2 escape. | Process |

**What was built**

| Change | Detail |
|---|---|
| OR-ed slots | slots became a `should` clause; verified against real OpenSearch that a two-slot request recalls ads for either slot |
| `search_after` paging | stable sort on `[_score, ad_ad_id]`; `ad_ad_id` added to the mapping as a sortable keyword, and a `mora:recall:max_results` cap (default 1000) bounds candidates per request |
| `Mora.Idempotency` | Redis-backed claim/complete/release; a retry replays the original response with `x-mora-idempotent-replay`, a concurrent identical request gets 409, a failed request releases its claim so it can be retried |
| Slot weights | slots carry a `weight`; `slot_weighting` request field (`linear` / `logarithmic`) generates them via `SlotWeightGenerator`; GSP discounts the charge and VCG scales its slot CTRs |
| `Mora.Auction` as the single path | `AuctionServer` / `AuctionServerWorker` and their poolboy config removed; `Mora.Auction` is now tested directly, including `normalize_bids/1` which had no direct coverage |
| `Mora.Planner` robustness | the slot a paced ad spends against falls back to its first eligible slot, so a missing placement no longer fails the request |
| `test/pipeline_smoke_test.exs` | the full pipeline against real Postgres + OpenSearch, mocking only the index name |

Two notes on the design:

- **A uniform per-slot weight discounts price, it does not reorder.** Every bid in a
  slot is scaled by the same factor, so the winner is unchanged; only the charge
  differs. Genuine reordering needs a per-(ad, slot) weight, which Mora does not carry
  yet. This is worth revisiting if position-aware ranking is ever wanted.
- **The recall cap truncates by relevance, not by bid.** Capping candidates *before*
  the auction means a high-bid ad can be cut by an irrelevant cap setting. That is
  normal for a candidate-generation stage, but it makes `max_results` a quality knob as
  well as a safety limit.

B5 is the one item deliberately left open: there is no session store to read, so
`query_session_data/3` remains a stub until Phase 2 introduces one.

---

## Phase 2: Authoritative budget ledger

*Estimated: 3-4 days*

**Status: complete.** Spend is enforced end to end: a serve holds budget, an
impression converts the hold to spend, and nothing can be overspent.

This is what makes Mora an ad server rather than an auction demo. See
[roadmap.md D2](roadmap.md#d2-postgres-is-the-authoritative-budget-ledger) for why
Postgres is the authority.

| # | Task | Fixes |
|---|---|---|
| 15 | **Schema.** Normalize budgets out of the `:map` columns into real tables: `ad_budget` (campaign total + currency + timezone), `ad_budget_daily_cap` (`ad_ad_id`, `day`, `cap`, index on `(ad_ad_id, day)`), `ad_spend_ledger` (append-only: `id`, `ad_ad_id`, `ad_campaign_id`, `adp_id`, `slot_id`, `amount`, `kind` `:impression`/`:click`, `occurred_at`, `source_id`, `track_id`), `ad_spend_reservation` (`id`, `ad_ad_id`, `slot_id`, `estimated_amount`, `status`, `expires_at`, unique on auction request id). Indexes on `(ad_ad_id, occurred_at)` and `(ad_campaign_id, occurred_at)`. | [A5](audit.md#a5-morameasurementad-is-entirely-stubbed) |
| 16 | **Reserve on win.** At auction time, a winning bid inserts a reservation row keyed by the auction request id. `Budget.available/1` = daily cap - `sum(ledger)` - `sum(active reservations)`, computed with a single atomic `UPDATE ... WHERE spent + pending < cap` (or `SELECT ... FOR UPDATE`) to avoid the read-then-write race between concurrent requests. Ads at zero availability are dropped from the candidate set before bidding. | [A5](audit.md#a5-morameasurementad-is-entirely-stubbed) |
| 17 | **Commit on impression.** The `mora_pixel` consumer converts a matching reservation into a `ad_spend_ledger` row and releases the reservation in one transaction. Unmatched impressions (no reservation, e.g. a lost retry) write a ledger row directly. A sweeper task expires stale reservations. | [A5](audit.md#a5-morameasurementad-is-entirely-stubbed) |
| 18 | **Fix pacing math.** `Pacing.compute/3` currently does `expected_spent / spent`, which explodes as `spent -> 0`. Add a floor, a max multiplier cap, guard `elapsed > total`, and suppress the bid entirely when over budget rather than dividing by ~0. Also guard the flight window. | Pacing correctness |
| 19 | **Replace `Mora.Measurement.Ad`.** Delete the hardcoded stubs; back `query_current_bid/2` and `query_spent/3` with real queries against the tables from #15. | [A5](audit.md#a5-morameasurementad-is-entirely-stubbed) |
| 20 | **Frequency capping.** Per-user / per-campaign impression counts with a Redis sliding window, checked during recall/bidding. | [B8](audit.md#b8-no-frequency-capping-no-dedup-no-per-user-limits) |

**What was built**

| Addition | Purpose |
|---|---|
| `ad_budget_daily_cap`, `ad_spend_reservation`, `ad_spend_ledger` | Cap + running totals, outstanding holds, and the append-only record of real spend |
| `lib/budget.ex` | `reserve` / `commit` / `release` / `sweep_expired` / `record_spend` / `spent_between`, plus integer-micros money conversion |
| `lib/budget/auction.ex` | `filter_available/2` before the auction, `reserve_winners/2` after it |
| `lib/budget/frequency_cap.ex` | Redis sliding-window impression cap per (publisher, ad, user) |
| `lib/budget/sweeper.ex` | Returns holds whose impression never arrived, on a timer |
| `lib/measurement/ad.ex` | Rewritten against the ledger |

Notes on the design:

- **Money crosses the boundary as integer micros.** The auction computes in floats;
  repeatedly adding fractional CPM amounts in float drifts. The conversion is
  `Decimal`-aware, because `sum/1` over a `bigint` comes back from Postgres as a
  `Decimal`.
- **The cap is a cache of the ledger, not the record.** The running totals are
  updated in the same transaction as the write, so the hot path never sums the
  ledger. The ledger is the durable truth and the two can be reconciled from it.
- **A cap may only be raised, never silently reset.** Resetting is explicit and
  closes outstanding reservations in the same transaction, because zeroing the
  totals while holds are live lets the sweeper decrement them a second time.
- **Frequency capping is best effort.** A Redis failure returns "under the cap"
  rather than suppressing a serve: refusing to serve is worse than occasionally
  over-delivering, and the ledger is what actually prevents overspend.
- The reservation is unique per `(request_id, ad_ad_id)`, so one ad cannot win two
  slots in a single request and a retry cannot reserve twice.

**Phase 2 precedes Phase 3 deliberately:** the ledger's write path is fed by the
Broadway consumer built in Phase 3, so defining the transaction semantics here gives
that consumer a contract to satisfy rather than letting it invent one.

---

## Phase 3: Split the pixel path

*Estimated: 3-4 days*

**Status: complete.** The request path no longer touches ClickHouse, the ledger is
committed by a consumer rather than inline, and the pixel path is deployed and scaled
independently of the auction.

| # | Task | Fixes |
|---|---|---|
| 21 | ~~**Restructure into an umbrella.**~~ **done as release modes** (see below). `apps/mora_core` (SignalCxr schema, `ApiToken`, `Mora.Vault`, shared config), `apps/mora` (serving), `apps/mora_pixel` (events). Move code, keep history readable, verify both releases boot. | [D1](#d1-the-pixel--event-path-is-split-into-its-own-service) |
| 22 | **Kafka producer.** `mora_pixel` publishes validated events to `mora.signal.cxr` and returns the 1x1 PNG with **no** ClickHouse access on the request path. Keep a bounded in-memory buffer (Broadway producer) so a broker blip degrades rather than fails. | [D](audit.md#d-missing-production-infrastructure) |
| 23 | **Broadway consumer.** `mora_pixel` drains the topic and materialises both sinks: the authoritative Postgres ledger (Phase 2 #17) and the ClickHouse analytics copy. Exactly-once-ish via idempotent writes keyed on the event id. | [D](audit.md#d-missing-production-infrastructure) |
| 24 | **Retire the old signal code.** Delete `Mora.Signal.Cxr` / `CxrServer` poolboy GenServers and the `Mora.ChRepo` write from the serving app entirely. Fix the ClickHouse `order_by: tuple()` sort key while the table is still small. | [B6](audit.md#b6-eventindex-bypasses-the-cxr-genserver-and-may-not-insert), [C](audit.md#c-dead-code-and-config-debt) |
| 25 | **Close the CTR/CVR feedback loop.** A periodic task in `mora_pixel` reads the ClickHouse aggregates and writes per-bid and system CTR/CVR into Redis via `Context.set_bid_context/1`. Nothing populates those keys today, so `Auction.Context` still falls back to hardcoded raises. | [A4](audit.md#a4-redis-context-keys-are-never-seeded-so-the-first-cpc-or-cpa-bid-hard-raises) |
| 26 | **CORS + real pixel SDK.** Point `browser/pixel_sdk/index.mjs` at the actual pixel service, ship it as a bundled asset, add the CORS headers a browser SDK needs. | [D](audit.md#d-missing-production-infrastructure) |
| 27 | **Rate limit the pixel endpoint** — per `adp_id` token bucket, sized far higher than the serving endpoint. | [D](audit.md#d-missing-production-infrastructure) |

**What was built**

| Addition | Purpose |
|---|---|
| `lib/signal/producer.ex` | Request-path publisher over `brod`; validates nothing, just enqueues and returns |
| `lib/signal/consumer.ex` | Broadway pipeline that drains the topic and writes both sinks in one pass |
| `lib/signal/feedback.ex` | Aggregates ClickHouse events into smoothed CTR/CVR and writes them to Redis |
| `lib/rate_limit.ex` + `lib/mora_api/plugs/rate_limit.ex` | Per-publisher token bucket, generous for the pixel and tight for the serve endpoint |
| `Mora.RateLimit` config | `serve_limit`, `pixel_limit` and their windows |
| CH migration `20260928000002` | Partitions `signal_cxr` by month and sorts it by `(adp_id, type, timestamp)` |
| Deleted | `Mora.Signal.Cxr`, `Mora.Signal.Cxr.CxrServer`, their poolboy config and tests |

Notes on the design:

- **The producer is `brod` directly, not a Broadway producer.** Broadway 1.2 has no
  externally-pushable producer API, and in `broadway_kafka` 0.4 the module called
  "Producer" is a *fetch-based Kafka source* — it subscribes as a consumer. So the two
  halves use different libraries on purpose: the smallest possible dependency on the
  request path, and Broadway where batching and acknowledgement control matter.
- **The pixel degrades, it does not fail.** A broker blip logs and drops the event;
  the advertiser's page still renders. The cost of that choice is that the ledger can
  miss a commitment, which is why the sweeper returns those holds rather than leaving
  budget stranded.
- **The analytics id is derived from the Kafka coordinates** (`topic:partition:offset`),
  so a redelivery after a crash overwrites the analytics row instead of duplicating it.
  The ledger is protected separately: a reservation can only be committed while it is
  still held, so a replayed impression is charged at most once.
- **Rate limiting fails open.** Refusing to serve because a limiter is down would turn
  a Redis blip into a revenue outage.
- **The ClickHouse table had to be re-created** for the sort key, so any existing
  events are gone. That is fine in development and is a deliberate migration in a
  real deployment, where the events would already live in the pixel service.

**How the split was delivered: `MORA_RELEASE_MODE`, not an umbrella.** The roadmap
originally said three apps. Release modes give the operational goal directly — two
nodes of one image, differing only in an env var, each deployed, scaled and failed
independently — without a wide mechanical change that touches every test:

```
MORA_RELEASE_MODE=serving   # the auction. Postgres, OpenSearch, Redis. No Kafka, no
                            # ClickHouse: an event outage cannot stop ad serving
MORA_RELEASE_MODE=pixel     # the pixel endpoint, consumer, sweeper, CTR/CVR loop.
                            # No OpenSearch: it never recalls
MORA_RELEASE_MODE=all       # both; the local default
```

`Mora.ReleaseMode` decides what starts and `MoraApi.Plugs.ReleaseScope` refuses routes
outside the role with a 404 *before* authentication, so the refusal is independent of
credentials. `Mora.Health` gates readiness on the dependencies that role actually has.

**What remains of task 21: the umbrella.** Code-level isolation is still valuable — a
`mora_core` / `mora_pixel` split would make it a compile error rather than a config
error for the serving app to reach for the event pipeline. Release modes deliver the
*operational* split; the umbrella would deliver *build-time* enforcement. It is left as
a follow-up because it is a wide mechanical change touching every test.

## Phase 4: Production readiness

*Estimated: 3-5 days*

**Status: complete.** Release builds and boots, health probes work, CI runs the same
gates as the local loop, credentials come from the environment, and tenant isolation is
enforced rather than assumed.

| # | Task | Fixes |
|---|---|---|
| 28 | **Rate limit `/ad_serve`** — per `adp_id` token bucket, the highest-value and most abusable endpoint. | [D](audit.md#d-missing-production-infrastructure) |
| 29 | **Observability.** Custom telemetry metrics (`ad_serve.latency`, `ad_serve.recall_count`, `ad_serve.win_rate`, `auction.errors`); structured logging with `request_id` / `adp_id` / `track_id`; `/health` and `/ready` per service. | [D](audit.md#d-missing-production-infrastructure) |
| 30 | **Deployability.** `mix phx.gen.release` for both apps, multi-stage Dockerfiles, separate image tags and deploy pipelines so `mora` and `mora_pixel` ship independently. Move every credential in `config.exs` to env vars with a documented `.env.example`. | [D](audit.md#d-missing-production-infrastructure) |
| 31 | **Fill in CI** — build, credo, `mix test` against a compose stack, per umbrella app. The workflow file is currently 0 bytes. | [D](audit.md#d-missing-production-infrastructure) |
| 32 | **Secrets & tenancy hardening** — token TTL and rotation, per-publisher limits, and an audit that no query can cross `adp_id`. This now spans both services via `mora_core`. | [D](audit.md#d-missing-production-infrastructure) |

**What was built**

| Addition | Purpose |
|---|---|
| `lib/metrics.ex` + emissions in the serve path | Recall yield, win rate, budget exhaustion, event lag — the numbers that say whether Mora is *working*, which latency alone never does |
| `lib/health.ex` + `/api/health/{live,ready}` | Liveness independent of dependencies; readiness gated only on Postgres and OpenSearch |
| `lib/rate_limit.ex` + plug | Per-publisher token buckets, generous for the pixel, tight for serve, failing open |
| `Dockerfile`, `.dockerignore`, `.env.example`, release | Multi-stage build on the pinned toolchain; every credential env-driven |
| `.github/workflows/ci-workflows.yml` | Real CI: five services, format, warnings-as-errors, credo, migrate, seed, test, release build |
| Token `exp` + `build_production_token/2` | Tokens expire on their own; a missing `exp` is refused rather than treated as never-expiring |
| `test/tenancy_test.exs` | Tenant isolation, enforced rather than assumed |

Notes on the design:

- **Readiness gates only on Postgres and OpenSearch.** Redis and ClickHouse are
  reported but not required: the frequency cap fails open and the pixel degrades to
  dropped events, so neither should take a node out of rotation.
- **Liveness must not depend on anything external**, or a ClickHouse blip has every node
  restarted in a loop.
- **Token expiry is checked at validation, not only at issue**, so a token that outlives
  its window stops working even though it was valid when minted. The TTL is capped at a
  year: beyond that, vault key rotation is the right invalidation tool.
- **`REQUIRE_PRODUCTION_TOKENS` defaults to true in production**, so a development
  credential cannot be replayed against a live deployment.
- **Tenant isolation needed real work.** The ledger keyed on `ad_ad_id` alone, which
  fails *open* because those ids are nanoids — nothing fails when the publisher filter
  is missing. The publisher is now part of the lookup, a reservation without one is
  refused, and an ad budgeted under a *different* publisher is not servable rather than
  looking "unbudgeted".

## Phase 5: Scale

*Backlog — size with traffic*

**Status: the unbounded-growth and operational items are done; the rest stay as a
backlog to be sized against real traffic.**

| Item | Status |
|---|---|
| ClickHouse retention | **done** — `signal_cxr` has a 180-day TTL |
| Ledger rollup | **done** — `ad_spend_daily`, with a rebuild task |
| OpenSearch zero-downtime reindex | **done** — recall searches an alias |
| Kafka partitioning | **done** — events are partitioned by `adp_id` and keyed by `target_id` |
| Auction result caching | **backlog** |
| Budget contention (per-slot caps, Redis buckets) | **backlog** |

### What was built

- **ClickHouse retention.** `signal_cxr` had no TTL, so it grew without limit while
  serving a purpose it is not good at. 180 days is deliberately generous: the CTR/CVR
  feedback loop reads that table, so the window has to cover a campaign's whole flight.
- **`ad_spend_daily` rollup.** `Mora.Measurement.Ad.query_spent/3` sums the ledger on
  the hot path of every paced bid, and the ledger is append-only and never truncated,
  so that sum got slower forever. The rollup is bounded by (ad, day). The ledger stays
  authoritative — `mix mora.rebuild_rollup` reconstructs the rollup from it.
- **Alias-based recall.** `Mora.Recall.GeneralAdsIndex` plus `mix mora.reindex_ads`:
  build a new physical index, fill it, repoint the alias atomically, prune the old one.
  Serving reads the alias, so a reindex is invisible to it.

Notes:

- **A slot-scoped spend query still falls back to the ledger.** The rollup is not
  slot-aware, so per-slot pacing pays the slow path by choice rather than making every
  request do.
- **The rollup starts empty on a fresh database** while the ledger may already hold
  history, so `spent_between/3` under-reports until `mix mora.rebuild_rollup` has run.
  That is a real deployment step, not an automatic one.

### Verification

A live reindex was run with 40 concurrent serves against it: **40/40 served normally**,
no empty responses and no errors. The alias resolved to the old index for some
requests and the new one for others, which is the point.

## Deferred: ML phase

`Axon` / `ExLA` are already in `mix.exs` and unused. The intended insertion point is
Phase 5+ as an optional `Mora.Ranker` behaviour, with the current heuristic as the
default implementation:

- Learned CTR/CVR prediction to replace the Redis system-CTR fallbacks in `Auction.Context`
- Budget-smoothing / learned pacing replacing `Pacing.compute/3`
- Ranking model over the recall candidate set before the auction

Until then, consider removing `Axon` / `ExLA` from `mix.exs` to cut build and boot time.

---

## Quick start

The current gap between a fresh checkout and a working ad serve:

```bash
docker compose up -d
mix setup
mix ecto.create && mix ecto.migrate
mix ch.create && mix ch.migrate
mix mora.ensure_general_ads_index
```

…then stop: there is currently **no step that writes ads to the index**
([A6](audit.md#a6-nothing-populates-the-opensearch-index)), and the pipeline raises on
any request that recalls an ad
([A1](audit.md#a1-slots-is-dropped-so-the-auction-raises-keyerror)).
Phase 0 items 1, 2, 5 and 6 close that gap.

## Phase dependency summary

```
Phase 0  unblock  ──┐
                     ├──► Phase 2  budget ledger (Postgres, authoritative)
Phase 1  correctness┘         │
                               ▼
                     Phase 3  split pixel path (Kafka + Broadway)
                               │
                               ▼
                     Phase 4  production readiness
                               │
                               ▼
                     Phase 5  scale          Phase 5+  ML (deferred)
```

Phase 2 precedes Phase 3 because the budget ledger's write path is fed by the
Broadway consumer built in Phase 3; building the ledger first lets its transaction
semantics be defined against a real ingest path.
