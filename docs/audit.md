# Mora — Gap Audit

Analysis of what's missing to make the pipeline work and to turn Mora into a usable
ad server. ML/ranking work is explicitly out of scope for now.

Every item references a concrete file and line. Severity:
🔴 breaks the pipeline · 🟠 wrong behaviour with real data · 🟡 quality / debt

Two architecture decisions are settled and change how several items are resolved — see
[roadmap.md § Architecture decisions](roadmap.md#architecture-decisions):

1. **The pixel / event path is split into its own service** (affects B6, B7, C, D).
2. **Postgres is the authoritative budget ledger; ClickHouse is analytics only**
   (affects A5 and everything budget-related).

---

### The consumer had never worked under Broadway

`Mora.Signal.Consumer.handle_message/3` returned the *context* (the third argument,
which Broadway passes as `:context_not_set`) instead of the `Broadway.Message`.
Broadway requires the message back, so it rejected every message. The unit tests passed
because they called the function directly and asserted it returned what they passed in —
they never exercised Broadway itself, so the contract the pipeline enforces was
untested. The consumer now returns the message, and the tests assert that explicitly.

### `String.to_existing_env/2` does not exist

It was in `config/runtime.exs` inside the `config_env() == :prod` block, so neither
`mix compile`, `mix test`, nor `mix release` ever evaluated it — only a *boot* would.
The release built and its health checks passed while the line was broken, because I
checked the build rather than booting. The release now boots as both roles with the
line corrected.

### Credo had never been enforced

`mix credo --strict` had **never passed** in this repository. The audit noted Credo
1.7.11 crashed on any sigil under Elixir 1.20, so the ~45 findings that were sitting
there had never blocked anything — which means the CI step added in Phase 4 would have
been red on arrival. Most were mechanical (alias ordering, nested modules) and are now
fixed; two files are excluded from the complexity check with the reason recorded in
`.credo.exs`, because both are structural: `lib/data/fields/integer_enum.ex` is a
code-generating macro, and `lib/recall/audience_user_context.ex` dispatches a targeting
function over arities that `Mora.Common.Expression` calls with `apply/2`, so the arities
have to exist as real clauses.

## Progress

**Phases 0–5 are complete.** The pipeline serves a real ad end to end, spend is
enforced by an authoritative ledger, the tracking pixel is off the request path and
runs as an independent node, the release builds and boots in two roles, and CI is green
end to end. Mora serves a real
ad end to end, spend is enforced by an authoritative ledger, the tracking pixel no
longer touches ClickHouse, the release builds and boots, CI runs, and tenant isolation
is enforced. See [roadmap.md](roadmap.md) for the phase task lists.

The one deliberate omission is the umbrella extraction that would deploy the pixel path
as a separate service: the two processes are wired and separable, but still run in one
application. That is task 21 and is called out in
[roadmap.md Phase 3](roadmap.md#phase-3-split-the-pixel-path).

| ID | Status |
|---|---|
| A1 slots dropped | **fixed** — `Mora.Auction.build_request/3` now passes slots through |
| A2 planner shape mismatch | **fixed** — new `Mora.Auction.Contract` projects OpenSearch hits into the shape the planner matches |
| A3 targeting a nonexistent column | **fixed** — `age_min`/`age_max` range overlap, gender compared as a string |
| A4 Redis keys unseeded | **fixed** — `mix mora.bootstrap` (idempotent, `--force` to overwrite) |
| A5 measurement stubbed | **fixed** — `Mora.Budget` ledger backs `Mora.Measurement.Ad`; pacing is bounded |
| A6 nothing populates OpenSearch | **fixed (dev)** — `Mora.Recall.AdsProjector` + `AdsIndexer` + `mix mora.index_ads`; a CDC feed is still Phase 5 |
| A7 raw pipeline response | **fixed** — new `Mora.Render` returns creatives, landing URLs and signed tracking URLs |
| B1 slots AND-ed | **fixed** — slots are now a `should` with `minimum_should_match: 1` |
| B2 unstable `from`/`size` paging | **fixed** — `search_after` over a stable sort, plus a hard result cap |
| B3 undefined association modules | **fixed** — `Mora.Repo.AdCampaign` / `AdCreative` now point at real modules |
| B4 shadowed `qualify_one/3` | **fixed** — removed |
| B5 session context stub | **open** — no session store exists yet |
| B6 event id never set | **fixed** — `SignalCxr` autogenerates the id |
| B7 two ingest paths | **fixed** — one changeset, and one ingest path through the Kafka consumer |
| B8 no dedup / frequency cap | **fixed** — idempotency guard plus a Redis frequency cap |
| C: `AuctionServer` pool unused | **fixed** — removed; `Mora.Auction` is the single path and is now tested directly |
| C: `SlotWeightGenerator` dead | **fixed** — weights now discount the auction price, selected per request |
| C: CI empty | **open** — Phase 4 |
| D: rate limits | **fixed** — per-publisher token buckets on both public endpoints |
| D: pixel path separated | **fixed** — `MORA_RELEASE_MODE=serving\|pixel` runs the two paths as independent nodes, each with its own readiness scope and route set |
| D: deploy / observability | **fixed** — release builds and boots, health probes, custom metrics, real CI, all credentials env-driven |
| D: secrets & tenancy | **fixed** — tokens expire, production tokens enforced in prod, `adp_id` part of every ledger lookup |
| D: CI was 0 bytes | **fixed** — real workflow; see the note below |
| D: unbounded growth | **fixed** — ClickHouse TTL and a ledger rollup |
| D: build-time isolation | **open** — release modes deliver the operational split; an umbrella would make it a compile error rather than a config error |
| D: reindex downtime | **fixed** — recall searches an alias; 40/40 serves clean during a live reindex |

### Additional defects found while fixing Phase 4

- **`Health.run_check/1` reported microseconds under a `duration_ms` key**, so a probe
  read "3211253ms" for a healthy OpenSearch. Fixed by measuring in microseconds and
  converting.
- **`has_budget?/2` used `is_binary/1` on a struct**, which is always false, so every
  ad looked unbudgeted. The three-state servability check it replaced was therefore
  returning "servable" for everything.
- **The ledger keyed on `ad_ad_id` alone.** Those ids are nanoids, so a missing
  publisher filter fails *open* and nothing fails: a caller who learned another
  publisher's ad id could read that publisher's budget, and a track id from one
  publisher could commit another's hold. The publisher is now part of the lookup, a
  reservation without one is refused, and an ad budgeted under another publisher is not
  servable rather than looking unbudgeted.
- **The release booted with a missing `cache_manifest.json`** and logged an error on
  every start; `mix assets.deploy` now runs before `mix release`.
- **`config/runtime.exs` defines a `defp` inside an `if` block**, which is a compile
  error, and then relied on a `defp` in a script being visible to lines above it, which
  it is not. Both only surfaced at release boot, not in `mix compile`.

### Additional defects found while fixing Phase 3

- **`put_cors_headers/1`'s return value was discarded.** Plug.Conn is immutable, so
  the original conn was passed to `resp_pixel_png/1` and every CORS header was
  silently dropped. A browser SDK would have been blocked cross-origin, and nothing
  failed visibly: the pixel still returned 200.
- **`Repo.update_all` aside, `brod` needs a topic producer before `produce_sync/5`
  works.** `start_link_client/3` only starts a client; without `start_producer/3` every
  publish returned `{:producer_not_found, topic}` and every event was dropped while the
  pixel still returned 200.
- **`broadway_kafka` 0.4's "Producer" is a fetch-based Kafka source**, not a push
  producer, and Broadway 1.2 has no externally-pushable producer API. Using it as a
  producer cannot work; the request path uses `brod` directly and Broadway consumes.

### Additional defects found while fixing Phase 2

All of these silently corrupted money rather than failing loudly, and none were
reachable by the pre-existing tests:

- **`Repo.update_all/2` returns `{count, result}`, not an integer.** Comparing the
  whole tuple to `1` was always false, so a reservation incremented
  `reserved_micros` and *then* reported `:insufficient_budget`. That stranded budget
  with no reservation row to release it — a slow, unbounded budget leak.
- **`Repo.transaction/2` rolls back when the function returns `{:ok, _}` or
  `{:error, _}`.** `reserve/1` returned `{:ok, reservation}` from inside the
  transaction, so it always rolled back and handed back a keyword list instead of a
  struct.
- **`set_cap/1` zeroed `reserved_micros` while live reservations still existed.** A
  budget top-up orphaned those holds, and the sweeper then released them a second
  time, driving `reserved_micros` to **−3.0**. A cap may now only be raised;
  resetting is explicit and closes the outstanding reservations in the same
  transaction.
- **`sum/1` over a `bigint` returns a `Decimal` in Postgres**, which the micros
  converter ignored, so every spend total read as `0.0`.
- **`Mora.Measurement.Ad` and `Mora.Measurement.Ad.query_spent/3` had the same
  `Decimal` problem**, and pacing therefore read zero spend for every campaign.
- **`ZCARD` is decoded by Redix as an integer, not a binary**, so
  `String.to_integer/1` raised inside a blanket rescue and the frequency cap
  silently reported every user as uncapped.
- **Ecto's query DSL has no arithmetic operators.** The conditional
  `cap_micros - spent_micros - reserved_micros >= ?` needs `fragment/1`; without it
  the budget check silently matched nothing.
- **`from` takes `update:`, not `set:`** — `set:` is only valid in the `update_all`
  opts form.

### Additional defects found while fixing Phase 0

These were not in the original audit; each one broke targeted ads against real data
and was hidden because the unit tests mocked the query.

- **`AudienceUserContext.ContextQuery.query_user_data/3` passed string field names to
  Ecto's `map/2` inside `select`**, which requires atoms. Any ad with real targeting
  raised `expected a list of fields in map/2 inside select`.
- **`query_user_data/3` returned a bare map where the caller expected `{:ok, map}`**,
  so `gen_context/5` always raised `MatchError` even once the query worked.
- **`Mora.Bidding.place_bids/1` nests the bid under `:bid` but the auction expected
  flat bids**, so `normalize_bids/1` hit its `raise "unknown bid type"` fallback.
- **`AudienceFilter.qualify_one/4` dropped every ad with no `target_spec`**, so all
  untargeted campaigns would have been served nothing.
- **The keyword/category recall queries targeted `keywords` and `categories`, which
  the index mapping never declared** — those two recall types could never match.
- **`Mora.ChRepo.SignalCxr` inserted rows with `id: nil`**; ClickHouse does not enforce
  `null: false` on MergeTree, so this failed silently rather than loudly.
- **`test/common/lru_cache_test.exs` was flaky** (~1 in 3 runs): `all/1` is backed by
  `Map.to_list/1` and the test asserted a strict order.
- **Credo 1.7.11 crashes on any sigil under Elixir 1.20.** Bumped to 1.7.19.

### Additional defects found while fixing Phase 1
- **`Mora.Bidding.Planner` only planned a paced bid when the ad had a
  `placement.slot_id`.** A budgeted ad without placement raised `FunctionClauseError`
  and took down the whole request; the slot is now resolved from placement, else from
  the ad's first eligible slot.
- **GSP ignored slots entirely when choosing winners.** It sorted bids purely by eCPM
  and paired the i-th bid with the i-th price, so a slot's CTR and position were never
  considered. It now fills each requested slot with the best bid for that position.
- **Position weighting was initially a mathematical no-op.** Grossing the price up by
  the slot weight and then dividing by it cancels out, and a weight uniform across a
  slot's bids cannot reorder them. The weight now *discounts the charge*, which is the
  standard position-discount model. Note the consequence: a uniform per-slot weight
  changes prices, never the winner. Reordering would need a per-(ad, slot) weight,
  which Mora does not carry yet.
- **Test isolation hazards, both of which caused real flakes.** Test modules share
  ad ids and `Mora.Auction.Context` keeps per-bid CTR/CVR/adjustment in Redis, so one
  module's leftovers changed another's eCPM. And `Mora.RedixTest` runs `FLUSHDB` on
  the shared test database, making any Redis-dependent test order-dependent. Tests now
  seed and clean the Redis state they need.

---

## A. Critical blockers

The pipeline cannot return a real ad from real data. Each of these fires in sequence
down the request path.

### A1. `slots` is dropped, so the auction raises `KeyError`

`lib/mora_api/controllers/ad_serve.ex:53-70` builds a pipeline containing `slots` (it is
a required field of `AdServeBody`), and `Recall` preserves it. But `Auction.do_auction/1`
(`lib/auction/auction.ex:6`) destructures only `%{id:, ads_biddings:, auction_type:}` and
calls:

```elixir
do_gsp_auction(%{id: id, bids: ads_biddings})   # slots never passed
```

`GSP.do_second_price_auction` then calls `Enum.take(length(req.slots))`
(`lib/auction/algorithm/gsp.ex:31`) → **`KeyError` on any request that recalls ≥1 ad.**

The tests pass only because `test/mora_api/controllers/ad_serve_test.exs` mocks the
search to return zero hits, hitting the `bids: []` early-return clause. The identical
bug exists in `AuctionServerWorker.do_gsp_auction/1`
(`lib/auction/auction_server_worker.ex:66-75`).

### A2. `Planner.plan/1` can never match a real recalled ad

`lib/bidding/planner.ex` matches on `%{aid: aid, bidding: %{cpm: cpm}}`. But:

- OpenSearch documents are keyed by **`ad_ad_id`**, and the mapping
  (`lib/mora/opensearch.ex:10-27`) has **no `aid` field**.
- There is **no `bidding` field** in the mapping either.

Every recalled ad falls through all six `plan/1` clauses → `FunctionClauseError`,
taking down the whole request. The bid → auction chain is unreachable with real data.
`test/bidding/planner_test.exs` passes because it hand-builds the `%{aid:, bidding:}`
shape that the system never actually produces.

### A3. `AudienceUserContext.user_fns/0` references a nonexistent column

`lib/recall/audience_user_context.ex:29-38` declares:

```elixir
"age_between" => {fn ctx, from, to -> Map.get(ctx, "age") >= from ... end, ["age"]}
```

`ad_users` has **`age_min` / `age_max`**, not `age`
(`priv/repo/migrations/20250423053101_create_ad_user_table.exs:13-14`). The compiled
attribute list `["age"]` is passed into `map(u, ^attrs)` in SQL → Postgres error
`column ad_users.age does not exist`.

Consequences: age targeting can never work, and **any** campaign whose
`audience_target` mentions `age_between` fails the entire request. Also `"male"`
compares against the atom `:male` while the DB column stores a string, so gender
targeting never matches.

### A4. Redis context keys are never seeded, so the first cpc or cpa bid hard-raises

`Mora.Auction.Context.get_system_context/1` (`lib/auction/context.ex:63-78`) does:

```elixir
case Redix.get_float(get_key_system_ctr()) do
  {:ok, ctr} -> ctr
  {:error, _} -> raise "System CTR not found"
end
```

`Auction.do_auction` → `normalize_bids` → `genfn_bid(:cpc/:cpa, bid)` hits this on the
**first** cpc or cpa bid. There is no bootstrap task and no seed — both
`priv/repo/seeds.exs` and `priv/ch_repo/seeds.exs` contain only comments.

Result: every cpc/cpa auction returns 500 on a fresh environment.

`Mora.Recall.RuntimeParams.get_recall_batch_size!()` has the same problem — the Redis key
`mora:recall:batch_size` is only ever set by `test/support/runtime_params_helper.ex`.

### A5. `Mora.Measurement.Ad` is entirely stubbed

`lib/measurement/ad.ex` returns hardcoded constants:

| Function | Returns |
|---|---|
| `query_current_bid(_, :cpm)` | `0.5` |
| `query_current_bid(_, :cpc)` | `0.03` |
| `query_current_bid(_, :cpa)` | `0.00065` |
| `query_spent(_, _, _)` | `10.0` |

Pacing therefore always multiplies by `expected_spent / 10.0`. **There is no spend store
anywhere in the system** — budget control is entirely fictional.

### A6. Nothing populates the OpenSearch index

This is the biggest gap. `mix mora.ensure_general_ads_index` creates the index and
mappings; `mix mora.update_general_ads_index` re-ran the same mapping call (both tasks have since been replaced by `mix mora.index_ads` and `mix mora.reindex_ads`)
call. **Neither writes a single document.**

There is no:
- CDC / outbox / change-data-capture feed from Postgres to OpenSearch
- admin or ingestion API to create publishers, campaigns, creatives or ads
- seed data (both seed files are comment-only)
- backfill or reindex job

Recall will always return zero results against real data, and no amount of fixing A1–A5
will change that.

### A7. The ad response is unusable even on success

`AdServe.index` (`lib/mora_api/controllers/ad_serve.ex:66-70`) returns the **raw internal
pipeline map** — including `recall_query`, `ads_recalled`, and internal bid objects —
serialized straight to the caller.

Missing: a render layer. There is no creative selection, no impression/click tracking
URLs built from `track_id`, no slot→ad assignment, no `ad_type`. A real ad server returns
renderable creatives. The declared OpenAPI response is also
`%OpenApiSpex.Schema{}` with no `type` set, so the contract is effectively unspecified.

---

## B. Correctness bugs

### B1. Slot filtering is AND, not OR

`OpensearchSearcher.build_slots_term_query/2` (`lib/recall/opensearch_searcher.ex:66-77`)
appends one `term` clause **per slot** into the single `must` array:

```elixir
must = must ++ [%{"term" => %{"slots" => slot}}]   # for every slot, recursively
```

Requesting slots `[a, b]` therefore requires an ad to have **both**. For multi-slot
inventory recall you want `should` with `minimum_should_match: 1`. This silently
under-recalls, and is invisible with single-slot requests.

### B2. `from`/`size` pagination without `sort` is non-deterministic

`build_final_query` (`lib/recall/opensearch_searcher.ex:47-53`) sets
`"from" => start, "size" => batch_size` with **no `sort` clause**. Without a stable sort,
deep pages will duplicate and drop hits. Recall returns inconsistent results run to run
and budget gets misallocated. Should be `search_after` on a stable key
(`_score` + `ad_ad_id` tiebreaker) or a proper scroll/PIT.

### B3. `AdCampaign` schema references undefined modules

`lib/data/repo/ad_campaign.ex:14,19`:

```elixir
belongs_to :publisher, Mora.AdPublisher, ...     # should be Mora.Repo.AdPublisher
belongs_to :ad_account, Mora.AdAccount, ...      # should be Mora.Repo.AdAccount
```

Neither `Mora.AdPublisher` nor `Mora.AdAccount` exists. These associations are dead —
Ecto will raise if the schema is ever actually loaded, and the ad hierarchy in Postgres
cannot be traversed in Elixir.

### B4. `AudienceFilter.qualify_one/4` has a shadowed clause

`lib/recall/audience_filter.ex:41` declares `qualify_one/3` (`_ad, _user_id, _session_id`)
while the real clause is `qualify_one/4`. Dead code; the arity mismatch hides the
intended contract.

### B5. `query_session_data/3` is a stub

`lib/recall/audience_user_context.ex:20-22` returns `{:ok, %{}}`. Session context is
never read, so `session_id` in the API contract does nothing at all.

### B6. `Event.index` bypasses the `Cxr` GenServer and may not insert

`lib/mora_api/controllers/event.ex:66` inserts directly via `ChRepo`, while
`Mora.Signal.Cxr` / `CxrServer` exist specifically to own that path. A grep for
`Cxr.add_event` finds **no caller in `lib/`** — the GenServer path is entirely dead.

Worse: `SignalCxr.changeset` (`lib/data/ch_repo/signal/cxr.ex:6`) has
`@primary_key {:id, :string, autogenerate: false}` and `id` is **not** in the cast list,
so `id` is never populated. Since the ClickHouse migration declares
`add :id, :string, null: false`, this insert should fail on a non-null constraint —
worth verifying directly, as it may be the whole event path.

### B7. Two divergent event ingest paths

`Cxr.handle_call` converts the event type with `SignalCxrType.to_int(type)`
(`lib/signal/cxr/cxr.ex:59`) before storing an int, while the controller path casts the
raw query param. Same table, two behaviours.

### B8. No frequency capping, no dedup, no per-user limits

Standard requirements for a usable ad server, entirely absent. There is no cap on how
often one user sees one campaign, and no protection against a retried request
double-counting spend or impressions.

---

## C. Dead code and config debt

| Item | Location | Note |
|---|---|---|
| `Mora.Auction.AuctionServer` | started at `lib/mora/application.ex:19` | **No `lib/` code calls it.** `AdServe` calls `Mora.Auction` directly, so the pool of 5+2 does nothing. Either route the serving path through it or delete it. |
| `Mora.Signal.Cxr.CxrServer` | `lib/mora/application.ex:20` | Same — no controller uses it (see B6). |
| `Mora.Auction.SlotWeightGenerator` | `lib/auction/slot_weight_generator.ex` | Grep finds **zero** references outside its own test. Linear/log position weights are never applied. |
| Kafka / Broadway / `Mora.Pulse` | `mix.exs:70`, `config.exs:82`, `test/support/kafka_helper.ex` | Dependency, config key and test helper all exist. **No Broadway pipeline, no producer, no consumer anywhere in `lib/`.** |
| `Axon` / `ExLA` | `mix.exs:97-98` | Declared, zero usage. Intended for the later ML phase — consider removing until then to cut build time. |
| `.github/workflows/ci-workflows.yml` | — | **0 bytes.** No CI at all. |
| `priv/repo/seeds.exs`, `priv/ch_repo/seeds.exs` | — | Comments only (root cause of A4, A6). |
| `lib/mora_web/controllers/page_html/home.html.heex` | — | Stock Phoenix splash page. |
| `browser/pixel_sdk/index.mjs` | — | Points at `https://your-tracking-endpoint.com/pixel`; not bundled or served. |
| Duplicate `Logger.error` + `IO.puts` | `lib/mora_api/controllers/ad_serve.ex:80` | Same stacktrace printed twice. |
| ClickHouse `order_by: tuple()` | `priv/ch_repo/migrations/20250407055553_create_signal_table.exs:8` | Sort key of `tuple()` with no elements is almost certainly not what was intended and will hurt query performance. |

---

## D. Missing production infrastructure

**Deployability**
- No `bin/`, no Dockerfile, no release config. `mix phx.gen.release` was never run, so
  despite the full prod block in `config/runtime.exs:1-90` there is no deployable
  artifact.

**Observability**
- No health or readiness endpoints for load-balancer / k8s probes.
- `MoraWeb.Telemetry` is the stock scaffold. No metrics for auction latency, recall
  size, win rate, pacing multiplier, or auction error rate.
- No structured logging with `request_id` / `adp_id` / `track_id` correlation.

**Security & abuse**
- No rate limiting on `/ad_serve` (highest-value, most abusable endpoint) or `/event`.
- No CORS on the event pixel, which a browser SDK must call cross-origin.
- Token format has no TTL and no rotation story.
- ClickHouse password `mora` and OpenSearch creds `admin/admin` are hardcoded in
  `docker-compose.yml` and `config.exs:70-96`. Only `ENCRYPTION_KEY`, `DATABASE_URL` and
  `SECRET_KEY_BASE` are env-driven.

**Correctness / ops**
- No ad-request id or idempotency guard (ties into B8).
- No partitioning or retention policy on the ClickHouse `signal_cxr` table, which will
  grow without bound.
- No index aliasing, so reindexing the OpenSearch index requires downtime.

**Structural**
- Ad serving and event ingest share one process, one release and one scaling profile.
  Under D1 these become separate umbrella apps (`mora`, `mora_pixel`) over a shared
  `mora_core`, with Kafka between the pixel producer and consumer. This also gives the
  budget ledger (D2) a clean ingest path.
- No transactional store for spend — the root cause of A5. Under D2 Postgres holds an
  authoritative `ad_spend_ledger` + reservation table, and ClickHouse receives an
  analytics copy that is never read for a budget decision.

---

## Summary table

| ID | Severity | Issue |
|---|---|---|
| A1 | 🔴 | `slots` dropped → `KeyError` in auction |
| A2 | 🔴 | `Planner` shape mismatch with real ad docs |
| A3 | 🔴 | `age_between` targets a nonexistent `age` column |
| A4 | 🔴 | Redis context keys unseeded → `raise` on first cpc/cpa bid |
| A5 | 🔴 | `Mora.Measurement.Ad` fully stubbed; no spend store |
| A6 | 🔴 | No code path writes to the OpenSearch index |
| A7 | 🔴 | Response is a raw internal debug dump |
| B1 | 🟠 | Slot filter is AND, should be OR |
| B2 | 🟠 | Unstable `from`/`size` pagination |
| B3 | 🟠 | `AdCampaign` references undefined modules |
| B4 | 🟡 | Shadowed `qualify_one/3` clause |
| B5 | 🟡 | Session context stubbed |
| B6 | 🟠 | Event path dead + `id` never set |
| B7 | 🟡 | Two divergent event ingest paths |
| B8 | 🟠 | No frequency capping or dedup |
| D | 🟡 | No CI, no release, no health checks, no rate limiting |
| D1 | — | Pixel path not split from serving (decision made) |
| D2 | — | No authoritative budget ledger (decision made) |

Continue to [roadmap.md](roadmap.md) for the plan to resolve these.
