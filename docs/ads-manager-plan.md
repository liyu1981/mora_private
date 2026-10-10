# Ads Manager — Plan

Status: **built.** M0 (management API), M1 (ledger metrics), M2 (delivery
analytics), M3 (hardening) and M4 (LiveView UI) are all implemented, including
the delivery test / demo UI (`/manager/test-drive`). See "What was built" at the
end for the module map.

Built (see the What was built section at the end for the module map):

- **M0** — campaign management API: `/api/v1/{accounts,campaigns,creatives,ads}`
  with write-through re-projection, the pause/resume/archive state machine,
  write-time validation of the map columns, budget endpoints over the ledger, and
  optimistic concurrency.
- **M1** — metrics API: `/api/v1/metrics/{summary,campaigns,ads,series}` from the
  Postgres ledger and its daily rollup, with a freshness watermark and zero-guarded
  rates.
- **M2** — delivery metrics: `/api/v1/metrics/delivery/{summary,campaigns,ads,series}`
  from the ClickHouse analytics copy, marked `consistent: false`, truncated to the
  180-day retention with a `truncated: true` marker, and degrading to a 503 on a
  node without the analytics store.
- **M3** — hardening: a token `scope` claim (`serve`/`manage`/`admin`) gating the
  manager, an audit trail written in the same transaction as every mutation, a
  separate manager rate-limit bucket, and `Idempotency-Key` support on creates.

Production exposure is gated by the `manage` scope: a serving token cannot manage.
Mint a manager token with `scope: "manage"` (or `"admin"`).

**M4 is built** — the LiveView UI at `/manager`, backed by the same context
modules the API uses (no second business-logic path):

- `/manager/login` — single-operator session auth; publisher id chosen at login
  and fixed in the session, so every LiveView reads its tenant the way the API
  reads it from the token. Password from config (`MORA_MANAGER_PASSWORD` in
  production; unset disables login rather than defaulting to a known string).
- `/manager` — dashboard: M1 summary, budget-today utilization, a daily-spend
  SVG chart, per-campaign table; the rollup-freshness watermark is rendered
  rather than hidden. A 7/30/90-day window picker (clamped, so a hand-edited URL
  cannot ask for an unbounded scan) and a delivery section from the analytics
  copy, labelled *approximate* and degrading to a note when the store is absent.
- `/manager/campaigns` — list with status filter and inline pause/resume/archive,
  going through `Mora.Campaigns.set_campaign_status/3` so a pause re-projects in
  the same transaction.
- `/manager/campaigns/:id` — campaign detail with its ads, per-ad ledger
  delivery (impressions/clicks), per-ad pause/resume, and daily-budget caps.
- `/manager/campaigns/:id/ads/new`, `/manager/ads/:id/edit` — the ad form: creative
  and cost-model selects, a fixed bid or a paced amount with a window, landing URL
  and flight window. The bid shape maps onto what `Mora.Campaigns` validates, so
  an ad that would project into no bid is refused at the keyboard.
- `/manager/campaigns/new`, `/:id/edit` — campaign form. Placement is a
  slot-list input; the audience target is a **structured builder** (gender + age
  range, covering the whole of the current function set) with a toggle to a raw
  JSON editor for expressions the builder does not model — and back, when the
  expression is one it can represent. Write-time validation errors render under
  the field.
- `/manager/creatives`, `/creatives/new`, `/creatives/:id/edit` — list with status
  verbs, and a form with structured fields for the render/recall keys (image,
  headline, body, keywords, categories). Keys the form does not model are
  preserved across a save, so a round trip cannot silently delete them.
- `/manager/accounts`, `/accounts/:id/edit` — list with inline create, and an
  edit form. The currency help text states that changing it relabels rather than
  converts.
- `/manager/test-drive` — the delivery test / demo UI: configure slots, objective,
  recall terms and an audience profile, run the real auction, see the funnel
  (recalled → could bid → passed budget → won) and which candidates dropped where;
  optionally fire the signed tracking pixels and watch the ledger and analytics
  copy record them. Reserve-budget and fire-tracking are opt-in and stated as such.

The UI consumes the same context modules the API does — no second business-logic
path.

An ads manager is the operator-facing half of Mora: today the only way to create a
campaign is `priv/repo/seeds.exs` or a mix task, and the only way to see whether it
worked is to query the tables by hand. This plan covers two capabilities:

1. **Campaign management** — CRUD over publisher → account → campaign → creative →
   ad, plus budget control and pause/resume.
2. **Metrics** — spend, delivery and rate metrics per campaign / ad, over a time range.

---

## Grounding in the current system

| Fact | Consequence for the manager |
|---|---|
| Auth is a per-publisher bearer token embedding `adp_id` ([api_token.ex](../lib/mora_api/common/api_token.ex)) | The API-first manager is tenant-scoped for free: every query filters on the token's `adp_id`. Tenancy is enforced, and `test/tenancy_test.exs` already exists to prove it. |
| Campaign status is **baked into the OpenSearch document** by `Mora.Recall.AdsProjector` | A pause that does not re-project the ad does not pause serving. Write-through re-index is mandatory, not an optimization. |
| Recall filters on `status` as a `must` clause | Paused/archived ads stop being recalled as soon as the index updates — status is a real kill switch. |
| Postgres is the authoritative budget ledger ([D2](roadmap.md#d2-postgres-is-the-authoritative-budget-ledger)); ClickHouse is analytics-only | Paid metrics (spend, paid impressions/clicks) read Postgres and work on a `serving` node with no ClickHouse. Rich analytics read ClickHouse and are eventually consistent — that difference must be visible in the API. |
| `Mora.Budget.set_cap/1` already encodes the raise-only / explicit-reset semantics | The manager exposes it rather than inventing new budget rules. |
| `MORA_RELEASE_MODE` scopes routes via `MoraApi.Plugs.ReleaseScope` | New `/api/v1/*` routes must be explicitly allow-listed per role. |
| `Mora.Common.Expression` parses audience expressions | Campaign `audience_target` can be validated at write time instead of failing (or silently never matching) at serve time. |

**Deliberately not in scope:** user accounts/roles for the UI beyond a single operator
login, billing/invoicing, and creative asset upload (creatives are specs today).

---

## Architecture decision: where the manager runs

The manager needs **write** access to Postgres and OpenSearch, and (for phase 2
metrics) **read** access to ClickHouse. Neither existing role has that combination:

- `serving` has Postgres + OpenSearch, no ClickHouse.
- `pixel` has ClickHouse + Postgres, no OpenSearch.

**Recommendation — phase the release-mode story with the metrics:**

| Phase | Shape |
|---|---|
| M0–M1 | Management + Postgres-backed metrics run on nodes allowed in `all` (dev) and added to the `serving` allow-list in production. Money metrics need no ClickHouse, so the serving node stays ClickHouse-free. |
| M2 | ClickHouse-backed delivery analytics are served by a new **`manager`** release mode (Postgres rw, ClickHouse ro, OpenSearch rw, no Kafka production, no auction). Alternatively, run the manager as `all` where the split is not yet operationalized. |

Do **not** put ClickHouse on the serving node to make metrics convenient — that
re-couples the event store to the auction, which Phase 3 deliberately undid.

---

## M0 — Campaign management API

*Estimated: 2–3 days*

A JSON API under `/api/v1/...`, authenticated by the existing bearer pipeline, every
query scoped to `conn.assigns.mora_adp_id`.

| # | Task | Notes |
|---|---|---|
| M0.1 | `Mora.Campaigns` context: CRUD for `AdAccount`, `AdCampaign`, `AdCreative`, `AdAd` on top of the existing schemas in `lib/data/repo/`. Replace free-form `changeset/2` validation with real rules. | Schemas exist and are tested (Phase 1, task 10); the context is new. |
| M0.2 | **Validate the map columns at write time.** `placement` must carry known slot ids; `audience_target` must parse with `Mora.Common.Expression`; `schedule` must be a valid flight window; `landing_spec` / `creative_spec` must match the shapes `Mora.Render` expects. | Today a malformed map is accepted and only fails (or silently never matches) inside the auction. |
| M0.3 | **Write-through re-index.** Every create/update that touches a servable ad calls `Mora.Recall.AdsProjector` + `AdsIndexer` for the affected ad in the same operation, so pause/resume is effective within one request. Batch a re-project of all of a campaign's ads on campaign-level status change. | This is the correctness core of the manager. CDC remains the Phase 5 follow-up; this is the seam it will replace. |
| M0.4 | Status transitions as verbs: `pause` / `resume` / `archive`, mapping onto the existing `ActiveStatus` enum. Refuse `archived → active`; require resume rather than silently reactivating on any update. | Prevents "edit the name, accidentally restart delivery". |
| M0.5 | Budget endpoints over `Mora.Budget`: read today's cap/spend/available per ad (`cap/3`, `available_micros/3`, `spent_between/3`), set a cap (`set_cap/1` with its raise-only, explicit-reset semantics surfaced as an API flag). | Money stays integer micros inside; the API boundary converts. |
| M0.6 | Routes + `ReleaseScope` allow-list + OpenApiSpex schemas + error contract (`422` validation, `404` cross-tenant *and* missing — indistinguishable by design, `409` stale update). | Follows the `AdServe` controller conventions. |
| M0.7 | Optimistic concurrency: `updated_at` (or a version column) checked on update; stale writes get 409. | Two operators editing one campaign is the normal case, not an edge case. |
| M0.8 | Tests: changeset/validation unit tests, and a real-stack test that creates a campaign through the API and asserts recall would match it (project → search), mirroring `test/pipeline_smoke_test.exs`. | The gap that let Phase 0 bugs escape was untested plumbing. |

**Not yet:** a UI. The API is the contract; the UI in M4 consumes it like any other
client, which also keeps the API honest.

---

## M1 — Metrics API (Postgres-backed, money + paid events)

*Estimated: 2 days*

Everything here reads Postgres only, so it runs on a serving node and is **exactly
consistent with the budget** — the numbers an advertiser sees are the numbers the
ledger charged.

| # | Task | Notes |
|---|---|---|
| M1.1 | `Mora.Manager.Report` context. Core queries: spend per campaign/ad/day from `ad_spend_daily`; paid event counts (impressions / clicks / actions) from `ad_spend_ledger` grouped by `kind`; outstanding holds from `ad_spend_reservation`. | The rollup is bounded by (ad, day) precisely so this endpoint stays fast ([Phase 5](roadmap.md#phase-5-scale)). The ledger is the fallback for slot-scoped or partial-day questions, same choice `Mora.Measurement.Ad` makes. |
| M1.2 | Endpoints: `GET /api/v1/metrics/summary?from&to`, `GET /api/v1/metrics/campaigns`, `GET /api/v1/metrics/ads`, `GET /api/v1/metrics/series?dimension=campaign\|ad&interval=day`. All tenant-scoped, all with a hard row cap and a refused unbounded range (default 90 days). | Series powers the UI charts in M4. |
| M1.3 | Derived rates computed once at the edge: CTR = clicks/impressions, CPA = spend/actions, CPC, CPM, budget utilization (spend / cap), pacing (spent vs elapsed fraction of flight). Guard every division against zero — the Phase 2 pacing bug (`expected_spent / spent`) is the cautionary tale. | |
| M1.4 | Response metadata states the source and consistency: `%{source: "ledger", consistent: true}`. ClickHouse-backed numbers in M2 set `consistent: false`. | Callers should never have to guess which store a number came from. |
| M1.5 | Rollup-freshness note: a fresh database has an empty `ad_spend_daily` while the ledger has history, so `mix mora.rebuild_rollup` is a deployment step, not an automatic one. The summary endpoint reports rollup watermark vs ledger max `occurred_at` so under-reporting is visible. | Documented trap from Phase 5; make it observable rather than surprising. |
| M1.6 | Tests against seeded data with real ledger rows: insert ledger/rollup fixtures, assert the numbers, assert cross-tenant requests see nothing. | |

---

## M2 — Delivery analytics (ClickHouse-backed)

*Estimated: 2–3 days*

Adds the volume/dimension metrics the ledger does not carry: raw fired events
(including ones that never became spend), per-user/session context, and rates smoothed
the way `Mora.Signal.Feedback` already does for the auction.

| # | Task | Notes |
|---|---|---|
| M2.1 | Reuse the `signal_cxr` query shapes from `lib/signal/feedback.ex` (`countIf(type = 0/1/2)` grouped by `context['ad_ad_id']`), parameterized by `adp_id` + time range + campaign/ad filter. | One query vocabulary, not a second ad-hoc analytics dialect. |
| M2.2 | Add campaign-level grouping by joining on the ad ids, or (better) extend the event `context` map at write time with `ad_campaign_id` so ClickHouse can group without a join. The consumer in `lib/signal/consumer.ex` is the single write path, so this is a one-place change. | Do this before building the endpoint, not after — backfill is otherwise impossible. |
| M2.3 | Time-bucketed series with `toStartOfInterval`, bounded by the 180-day TTL; requests outside retention return an explicit truncated-range marker. | |
| M2.4 | `manager` release mode (or documented reliance on `all`) so these routes have a home; `ReleaseScope` allow-list updated. | |
| M2.5 | Mark every ClickHouse-sourced field `consistent: false` and label the UI "approximate". | Event loss on a broker blip is a designed-in trade-off (Phase 3); the metrics must not pretend otherwise. |

---

## M3 — Hardening

*Estimated: 1–2 days*

| # | Task | Notes |
|---|---|---|
| M3.1 | **Audit log.** New table `ad_manager_audit`: `adp_id`, actor (token id / source_id), action, entity type/id, before/after diff, timestamp. Written in the same transaction as the mutation. | Budget and status changes are money decisions; who made them must be answerable. |
| M3.2 | Separate, generous rate-limit bucket for management routes (they are low-volume and high-value); reuse `Mora.RateLimit` with a new profile. | |
| M3.3 | Mutation idempotency keys mirroring `Mora.Idempotency`, so a retried create cannot double-create. | |
| M3.4 | Auth review: tokens today are per-publisher with no capability distinction. Add a `scope` claim (`serve` / `manage` / `admin`) checked at validation; old tokens without it default to `serve` only. | A leaked serving token should not be able to raise a budget cap. |
| M3.5 | Credo/format/CI gates for the new code; extend `test/tenancy_test.exs` to cover every management and metrics route. | |

---

## M4 — LiveView UI

*Estimated: 3–4 days*

A `/manager` section in `MoraWeb` (LiveView is already a dependency), consuming the
M0–M2 API through the same context modules it wraps — no second business-logic path.

| Page | Contents |
|---|---|
| Dashboard | Today's spend vs cap across campaigns, delivery counts, pacing warnings, budget-exhausted alerts |
| Campaigns | List with inline pause/resume; status, flight window, budget utilization bars |
| Campaign detail | Ads + creatives, per-ad metrics, a spend/delivery time-series chart, budget controls |
| New/Edit campaign | Multi-step form: objective → audience (expression builder over `Mora.Common.Expression`) → placement → schedule → budget → creative |
| Login | Single-operator session auth (a real `users` table replacing the scaffold `Mora.User`, `phx.gen.live_auth` or a minimal plug session) |

Charts: server-rendered SVG (or a tiny bundled JS chart lib under `assets/`) — no
dashboard framework. The pixel SDK precedent in `browser/` shows the repo's preference
for shipping the smallest thing that works.

---

## Sequencing and dependencies

```
M0 (management API) ──► M1 (money metrics) ──► M4 (UI)
                            │                    ▲
                            └──► M2 (CH metrics) ┘
M0 ──► M3 (hardening; M3.4 before any production UI exposure)
```

- **M0 first**: without write-through re-index, neither the UI nor metrics can trust
  that what they show is what serves.
- **M1 before M2**: money metrics are authoritative and simpler; delivery analytics
  need the event-context change (M2.2) and a release-mode decision.
- **M3.4 (token scopes) gates production exposure** of the whole manager.

## Risks

| Risk | Mitigation |
|---|---|
| Re-index on write fails (OpenSearch down) → pause silently ineffective | Fail the request loudly (5xx), do not half-apply; Postgres is unchanged, so retry is safe. Consider a periodic Postgres→index reconciliation task as backstop. |
| Ledger scan for counts is slow at scale | Counts move to the `ad_spend_daily`-style rollup (or a new `ad_event_daily`) when the ledger grows; same rebuild-from-ledger pattern as `mix mora.rebuild_rollup`. |
| Two operators + the sweeper mutating caps/reservations concurrently | All cap mutations already run in one transaction with reservation closing (Phase 2); the API must go through `set_cap/1`, never touch totals directly. |
| Metrics show spend the ledger later reverses (adjustments) | `SpendKind` already has `:adjustment`; reports include it as its own series rather than netting silently. |

---

## What was built (M0 + M1)

| Addition | Purpose |
|---|---|
| `lib/campaigns.ex` | `Mora.Campaigns`: tenant-scoped CRUD for accounts / campaigns / creatives / ads, the pause/resume/archive state machine, write-time validation of the map columns, budget endpoints over `Mora.Budget`, and the write-through re-projection transaction |
| `lib/manager/report.ex` | `Mora.Manager.Report`: summary / per-campaign / per-ad / daily-series metrics from the ledger and rollup, zero-guarded rates, and the rollup-freshness watermark |
| `lib/mora_api/controllers/manager.ex` | shared controller plumbing: tenant from the token, the error → HTTP status mapping, JSON serialization |
| `lib/mora_api/controllers/manager/{accounts,campaigns,creatives,ads,metrics}.ex` | the endpoints |
| `lib/mora_api/controllers/manager_schemas.ex` | OpenApiSpex schemas, merged into `MoraApi.ApiSpec` |
| `AdsIndexer.reindex_ads/2` | the single-ad / ad-set projection seam the manager writes through, tenant-scoped |
| migration `20261009000001` | microsecond `updated_at` on the four campaign tables, so optimistic concurrency can tell two same-second writes apart |
| `test/support/test_indexer.ex` | the `:ads_indexer` seam's test double: `:noop` / `:record` / `:fail` modes |

**Design notes:**

- **Projection is inside the write transaction.** A pause that has not reached the
  OpenSearch document is not a pause, so the re-projection commits atomically with
  the Postgres write; if it fails, the write rolls back and the request is a 503.
  The residual risk (projection succeeds, commit fails) leaves the index *ahead* of
  Postgres, which `mix mora.index_ads` reconciles — the opposite order would leave a
  paused campaign *serving*, which is the worse failure.
- **Archived is terminal.** `archived → active` is refused even by `resume`; the way
  back is a new entity, so history stays readable. Regular updates do not cast
  `status` at all, so editing a name cannot restart delivery.
- **Rates with a zero denominator are `nil`, not `0.0`.** A campaign with one
  impression and no clicks has a real 0.0 CTR (the denominator is the impression)
  but an *undefined* CPC — rendering the latter as 0.0 would be a confident lie a
  chart would render.
- **The metrics read Postgres only**, and every summary carries a freshness
  watermark (`rollup_through`, `ledger_through`, `under_reported`) because the
  rollup is a cache of the ledger and starts empty on a fresh database.
- **The tenant never comes from the body.** `put_tenant/3` overwrites any
  body-supplied `adp_id`, and cross-tenant reads and writes are 404s
  indistinguishable from missing ids.

**Verified:** 43 new tests (context, report, HTTP surface, release-mode boundary)
plus an end-to-end run against real Postgres and OpenSearch: create → project →
pause → campaign-pause each reached the live index document.

---

## What was built (M2 + M3)

### M2 — Delivery analytics (ClickHouse-backed)

| Addition | Purpose |
|---|---|
| `lib/manager/delivery_report.ex` | `Mora.Manager.DeliveryReport`: fired-event counts from `signal_cxr`, grouped by the `ad_campaign_id` / `ad_ad_id` the consumer writes into each event's context — no join back to Postgres |
| `lib/mora_api/controllers/manager/delivery_metrics.ex` | `GET /api/v1/metrics/delivery/{summary,campaigns,ads,series}` |
| Dashboard delivery section | Fired-event counts on `/manager`, labelled *approximate* |

**Design notes:**

- **The ledger says what was billed; ClickHouse says what was fired.** Both are
  true of different things. Every delivery response carries `consistent: false`,
  and the dashboard never presents fired counts as billed fact.
- **A window past the 180-day retention is truncated and says so.** A silently
  shortened window would under-report and read as a delivery drop; the
  `truncated: true` marker names the cause.
- **It degrades, it does not fail.** The analytics copy lives on the pixel path;
  a serving-only node has no ClickHouse. The read returns `{:error, :unavailable}`
  rather than raising, the endpoint answers 503 naming what is missing, and the
  dashboard section shows a note instead of crashing. A 200 with zeroes would be a
  lie that reads as a delivery outage.
- **The grouping uses the event `context`, not a join.** A reporting query that
  needs both stores to agree before it can answer is a query that cannot answer
  during an outage (M2.2 was already done: the consumer writes `ad_campaign_id`
  into the context map).

**A real bug this uncovered:** `Mora.Signal.Feedback` passed query parameters in a
format the ClickHouse driver does not bind (`["String", adp_id]` instead of a map),
so its CTR/CVR queries had been failing silently — rescued into empty counts, and
the auction quietly bid on smoothed priors instead of observed rates. Fixed, and
pinned by `test/signal/feedback_test.exs` against real ClickHouse so it cannot
recur silently. This is exactly the class of bug the missing coverage allowed.

### M3 — Hardening

| Addition | Purpose |
|---|---|
| Token `scope` claim (`MoraApi.Common.ApiToken`) | `serve` / `manage` / `admin`; a leaked serving token cannot raise a budget cap |
| `lib/mora_api/plugs/require_scope.ex` | 403 (not 404) naming the missing scope, so an operator knows what to mint |
| `lib/audit.ex` + `ad_manager_audit` table | Who changed what, in the same transaction as the mutation |
| `MoraApi.Controllers.Manager.Audit` | `GET /api/v1/audit` — the trail, tenant-scoped |
| Manager rate-limit bucket | Separate per-publisher bucket, so a manager script cannot crowd out ad requests |
| Idempotent creates | `Idempotency-Key` header on creates, reusing `Mora.Idempotency` |

**Design notes:**

- **The absent scope claim is least privilege, not legacy privilege.** A token
  minted before scopes existed has none and is treated as `serve`, so old tokens
  keep working but gain no new capability. A scope value that is not one of the
  known three invalidates the whole token rather than demoting it.
- **An unattributable change is not applied.** The audit row is written inside the
  mutation's transaction; if it fails, the mutation rolls back. A change with no
  audit row and a no-op with one are both impossible.
- **The diff is the fields that moved,** not a copy of the row — enough to answer
  "who raised this cap, and from what", without becoming a second copy of the data
  to secure and rotate.
- **The actor is the path, not a person.** The token's `source_id` for API writes,
  `"manager-ui"` for the LiveViews. The system has no user model; the audit table
  exists so a real operator identity has somewhere to land when there is one.
- **Creates are idempotent only when asked.** A client that sends no
  `Idempotency-Key` has given nothing to guard with, so the create runs as-is. A
  failed create releases its key, so a retry is not met with a phantom replay.

**Verified:** 37 new tests (delivery report against real ClickHouse, the feedback
fix, scopes, audit, idempotency, release-mode boundary), plus the existing suite.

### M4 (completed) — the rest of the UI

The first M4 slice covered login, the dashboard, the campaign list and the JSON
textarea forms. This completes the remaining surface:

| Addition | Purpose |
|---|---|
| `MoraWeb.Manager.AdFormLive` | Ad create/edit: creative and cost-model selects, a fixed bid or a paced amount with a window, landing URL, flight window. The bid shape maps onto what `Mora.Campaigns` validates |
| `MoraWeb.Manager.CreativeFormLive` | Creative create/edit with structured fields for the render/recall keys; unknown spec keys survive a save |
| `MoraWeb.Manager.AccountFormLive` | Account edit; the currency help text says a change relabels rather than converts |
| Audience builder | The campaign form's `audience_target` is now gender + age controls (the whole of the current function set) with a toggle to a raw JSON editor and back |
| Per-ad delivery | The campaign detail shows per-ad ledger impressions/clicks alongside the budget bar |
| Window picker | The dashboard takes a clamped 7/30/90-day window via `live_patch` |

**Design notes:**

- **The audience builder covers the whole function set, and says so when it does
  not.** The three targeting functions are `male`, `female` and `age_between`; the
  builder expresses all of them. An expression it cannot represent — an `or`/`not`,
  an unknown function — opens in (and stays in) the JSON editor rather than being
  silently reshaped. Toggling back parses the JSON, so a round trip through the
  builder does not destroy an expression it cannot model.
- **A creative round trip preserves keys the form does not model.** A structured
  form over a free-form map must not delete what it cannot represent; the spec is
  merged, not replaced.
- **An ad that would bid nothing is refused at the keyboard.** The form hands the
  context an empty budget map when neither bid nor paced amount is filled, so the
  validation names what is missing instead of the ad silently never serving.
- **The window picker is clamped.** A hand-edited `?days=9999` falls back to the
  default rather than becoming an unbounded scan.

**Verified:** 413 tests pass (9 new for the forms, plus the updated audience
builder tests); credo --strict clean. Every new page was driven over real HTTP
against seeded data.

---

## What was built — the delivery test / demo UI (`/manager/test-drive`)

A page to answer the question an operator actually has when a campaign "is not
serving": *where in the pipeline did my candidate disappear?* It runs the **real**
auction — the same recall → bid → budget-filter → auction → render path
`/api/ad_serve` runs — and can fire the tracking pixels and show what the ledger
and analytics copy recorded.

| Addition | Purpose |
|---|---|
| `lib/test_drive.ex` | `Mora.TestDrive`: runs the real pipeline, upserts the audience profile into `ad_users`, fires the signed pixels over HTTP, reads back evidence |
| `lib/mora_web/live/manager/test_drive_live.ex` | The `/manager/test-drive` page: request form, funnel, winners table, tracking + evidence panel |
| `:pixel_firer` seam | Tests swap the pixel fire rather than mock Finch — Snap shares the Finch pool for recall, so mocking it would break the search too |

**Design notes:**

- **The funnel is the point.** Every stage's ad ids are reported — recalled,
  could bid, passed budget, won — plus which candidates dropped out at each stage
  (`dropped_no_bid`, `dropped_budget`, `dropped_auction`). A missing candidate
  comes with the reason it is missing, which is the question, not just the answer.
- **The audience profile is a real `ad_users` row**, upserted before the run.
  The profile you configure is the profile the filter matches — not a local
  override. A blank gender/age is *unknown*, which fails every gender/age
  predicate; the page says so rather than implying a blank matches everyone.
- **Firing tracking is a real pixel fire.** The impression and click URLs are the
  signed ones the auction produced, fetched over HTTP against this endpoint —
  signature verification, the producer, the consumer, the ledger commit and the
  ClickHouse write all run exactly as for a browser.
- **The evidence is re-checkable, not promised.** The consumer is asynchronous,
  so an event fired a moment ago may not be recorded yet. The page polls a few
  times and always offers a re-check; what cannot be read (a serving-only node
  with no analytics store) is reported as unavailable, not as zeroes.
- **Reserving is opt-in, and off by default.** A real serve holds budget for its
  winners; a test that held budget on every run would drain the cap through
  clicking. Off, the auction still *filters* on available budget — the result
  stays realistic — it just holds nothing, and a fired impression records at zero
  cost. The page states this, so a demo is not mistaken for a dry run.

**Verified:** 435 tests pass (22 new: the context against real OpenSearch/Redis/
Postgres, and the LiveView page). Every page section was driven over real HTTP
against seeded data.
