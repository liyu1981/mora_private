# Replacing OpenSearch with Meilisearch: feasibility

**Question:** can `mora_general_ads` (the ad recall index) be served by Meilisearch
instead of OpenSearch, without losing guarantees the serving path relies on?

**Verdict: technically feasible, but unlike the Kafka→Redis question this one is net
negative on capabilities the project has explicitly built and verified.** The single
real gain is operational — a 256 MB JVM with memlock tuning becomes a ~50 MB Rust
binary. The costs are concrete: Meilisearch has **no aliases** (the zero-downtime
reindex is a finished, load-verified feature), **no cursor pagination** (recall pages
with `search_after` on the serve hot path), and **no query DSL** (`custom_query`
forwards raw OpenSearch JSON from a public API endpoint). Before spending on it, read
§7: for this document shape, Postgres is arguably the better answer than either.

---

## 1. What OpenSearch is actually used for

Verified by reading every query in `lib/recall/`. There are no aggregations, no
highlighting, no `script_fields`, no percolators, no kNN, no cross-index search
(`rg "aggs|highlight|script_fields|knn|percolate" lib/recall` → nothing).

| # | Requirement | Where |
|---|---|---|
| R1 | Exact `term` filters on `status`, `adp_id`, `objective` | `opensearch_searcher.ex` `build_active_term_query/1`, `build_adp_term_query/2`, `build_objective_term_query/2` |
| R2 | OR over `slots` — "a bare slot list means the ad is eligible for *any* of them" | `build_slots_should_query/2`, `minimum_should_match: 1` |
| R3 | A nested expression DSL (`%{and:}/{or:}/{not:}`) compiled to `bool`/`must`/`should`/`must_not` | `query_builder.ex` |
| R4 | A scored text `match` on `keywords` for keyword recall | `query_builder.ex` `build_recall_query(:keyword, …)` |
| R5 | `custom_query`: **raw OpenSearch DSL passed through verbatim** from the request | `query_builder.ex:32` (`def build_recall_query(:custom_query, query), do: query`), `recall.ex:78`, public schema at `ad_serve_schemas.ex:43-50` |
| R6 | Deep paging by `search_after` over a stable sort, page size from Redis, hard cap | `opensearch_searcher.ex` `@sort [%{"_score"=>"desc"}, %{"ad_ad_id"=>"asc"}]`, `put_search_after/2`, `general_searcher.ex` `fetch_search_results/4` |
| R7 | Zero-downtime reindex via an **alias swap**, versioned physical indices, orphan pruning | `general_ads_index.ex` (`swap_alias/1`, `current/0`, `prune_orphans/0`), `mix mora.reindex_ads`, verified at 40/40 concurrent serves |
| R8 | Explicit mappings, `dynamic: false`, and `enabled: false` object fields stored in `_source` but not indexed | `general_ads_index.ex` `mappings/0` — with a long comment about `mapper [audience_target.and] cannot be changed from long to text` |
| R9 | `_id` = `ad_ad_id`; `?refresh=true` so a freshly indexed ad is immediately recallable | `general_ads_index.ex` mapping comment, `ads_indexer.ex`, `pipeline_smoke_test.exs:90` |
| R10 | Required readiness probe in `serving` mode | `health.ex:26` → `/_cluster/health` |

Note the shape of this: **one equality-filtered, relevance-optional, small catalog,
rebuildable from Postgres.** That is not a distributed-search-engine workload. It is a
filtered table read with a text bonus.

---

## 2. Mapping onto Meilisearch

| Req | OpenSearch today | Meilisearch | Verdict |
|---|---|---|---|
| R1 | three `term` clauses in `bool.must` | `filterableAttributes` + `status = "active" AND adp_id = "p" AND objective = "reach"` | ✅ simpler and faster |
| R2 | `bool.should` + `minimum_should_match: 1` | `(slots = "a" OR slots = "b")` in the filter string | ✅ `OR` has been supported since v1.3 |
| R3 | `must` / `should` / `must_not` | `AND` / `OR` / `NOT` in the filter expression | ✅ but semantics on **arrays** must be verified, not assumed — `NOT` on a multi-value field is "has none of these", and ES `must_not` on a keyword array is not obviously identical |
| R4 | `match` on `keywords`, scored | `q` + `searchableAttributes: ["keywords"]` | ✅ **plus a behaviour change**: typo tolerance and stemming are on by default, silently widening recall. Pin `matchingStrategy: "all"` and turn off typo tolerance if over-recall is a concern |
| R5 | caller supplies OpenSearch JSON | **no DSL exists** | ❌ **blocker** |
| R6 | `search_after` over a stable sort | `offset`/`limit` only | ❌ **regression** |
| R7 | alias → `POST /_aliases` atomic swap | **no aliases**; `POST /swap-indexes` (v1.12+, swap *contents* of two indexes) or an app-side index-name switch | ❌ **blocker** |
| R8 | `dynamic: false` + `enabled: false` | `searchableAttributes` / `filterableAttributes`; whole document always returned | ✅ the whole workaround disappears |
| R9 | `_id` = `ad_ad_id`, `?refresh=true` | per-document `id` field; writes are **async tasks** | ⚠️ needs task-polling instead of `refresh=true` |
| R10 | `/_cluster/health` | `GET /health` | ✅ |

### R5 in detail — `custom_query` is the awkward one

It is a **documented public API feature**, not an internal detail. The OpenAPI schema
publishes it (`ad_serve_schemas.ex`, `CustomQueryRecall`, `query: %Schema{type: :object}`)
and the example in the schema is literal OpenSearch DSL
(`%{"bool" => %{"must" => [%{"match" => …}, %{"range" => …}]}}`). Callers can today send
a `range`, a `fuzzy`, a nested `bool` — anything. Meilisearch has no equivalent
vocabulary. Migrating it means either:

- a new `recall.type: "custom_filter"` taking a Meilisearch filter string, with
  `custom_query` deprecated and both accepted for a release, or
- keeping a filter-expression grammar and translating the *common* subset, rejecting
  the rest — a silent capability loss for anyone using `range` today.

Either way it is a **breaking public API change** and a versioning exercise.

### R7 in detail — losing aliases costs the most

`GeneralAdsIndex` (230 lines) + `mora.reindex_ads` exist to make one thing true: a
rebuild never interrupts recall. The audit records it as *done* and the roadmap records
the verification ("40/40 served normally… the alias resolved to the old index for some
requests and the new one for others, which is the point"). Meilisearch's options:

1. `POST /swap-indexes` — atomically exchanges the *contents* of two indexes. Closest
   analogue, but it needs both indexes to exist, it is not an alias, and every writer
   must be pointed at the right one during the build.
2. App-side flip — put the index name in Redis (alongside `mora:recall:batch_size`) and
   have the searcher read it. Cheap, but it is a config change, not an atomic store
   operation, and in-flight requests can straddle it.

Both are a real redesign of a module that is currently correct.

### R6 in detail — offset paging on the hot path

`search_after` was a deliberate fix, and the moduledoc says why: *"Without an explicit
sort, `from` offsets are non-deterministic and deep pages both duplicate and drop
hits."* Meilisearch is deterministic when sorted, so the *correctness* half of that
argument disappears. The *performance* half does not: Meilisearch implements `offset` by
walking, so cost grows with depth. The effective ceiling is small —
`get_recall_max_results/0` defaults to **1000**, and the test batch size is **80** — so
worst case is ~13 shallow-to-medium pages. Acceptable, but it is a latency
regression on `POST /api/ad_serve`, and `maxTotalHits` (default 1000 per index) has to
be raised deliberately or the cap silently truncates.

---

## 3. Pros

1. **Footprint — the real win.** `docker-compose.yml` currently runs OpenSearch with
   `-Xms256m -Xmx256m`, `bootstrap.memory_lock=true`, `ulimits memlock 65536`,
   `nofile 65536`, and a 256 MB heap. Meilisearch is a single Rust binary, no JVM
   tuning, no memlock, no ulimits — tens of MB. CI drops a service that takes ~20-30 s
   to become healthy. For an ad catalog this is real, and it is the strongest argument
   in the whole document.
2. **R8's entire workaround class disappears.** `dynamic: false`, `enabled: false`, and
   the documented `mapper … cannot be changed from long to text` failure exist only to
   tame ES dynamic mapping. Meilisearch is schemaless with explicit attribute lists.
   Delete the long comment in `general_ads_index.ex` and a class of production incident
   with it.
3. **Simpler mandatory filtering.** The four fixed filters become one filter string.
4. **The index is disposable, so Meilisearch's weaker durability is free.** Postgres is
   the source of truth; the index is a projection rebuilt by `mix mora.reindex_ads`.
   Meilisearch snapshots asynchronously and does not fsync per document — which would
   be disqualifying for a queue (see the Kafka→Redis note) but costs nothing here,
   because losing this index costs a rebuild, not data.
5. **Relevance quality for free.** Typo tolerance ("iphnoe" still recalls) is a real
   product improvement for keyword recall, and Meilisearch's ranking is respectable for
   a short keyword list.
6. **Native multi-tenancy.** Tenant tokens with a `search`-scoped filter on `adp_id` are
   a first-class concept. Not needed today (one `adp_id` per request is filtered in the
   query), but it is the right primitive if per-publisher API keys ever land.
7. **Drop `Snap`.** It is an Elasticsearch-specific client. Replaced by ~100 lines of
   `Finch`/`:httpc` — you lose `Snap.SearchResponse`/`Snap.Hit` typed structs and the
   400-`resource_already_exists_exception` match in `create_index/1`, and gain full
   control over retry/backoff.

## 4. Cons

1. **No aliases** → the zero-downtime reindex must be redesigned (R7). This is the
   biggest single loss.
2. **`custom_query` is a breaking public API change** (R5).
3. **No cursor pagination** (R6) → offset paging, O(depth), on the serve path.
4. **Sort semantics change.** Meilisearch cannot sort by relevance *and* a field. Today's
   `[_score desc, ad_ad_id asc]` must become either Meilisearch's ranking (no stable
   tiebreak) or `ad_ad_id:asc` (deterministic, no relevance). Note that for **category
   recall the scores all tie** — every clause is a `term` — so `ad_ad_id:asc` is
   *exactly* equivalent there. Only keyword recall (R4) has a real relevance ordering
   to lose.
5. **Single-node only.** OpenSearch shards and clusters; Meilisearch is one node
   (sharding is preview/experimental). Today's OpenSearch is a single container, so this
   is not a regression *now* — but `docs/roadmap.md` parks Phase 5 as "backlog — size
   with traffic", and this is precisely the axis it will bite on.
6. **No mature Elixir client**, so error mapping, retries and typed responses all become
   hand-written.
7. **Auth model changes.** OpenSearch runs locally with `DISABLE_SECURITY_PLUGIN=true`.
   Meilisearch requires a **master key, always**, including in dev and CI. New secret in
   `.env.example`, new env var in `config/runtime.exs`, new value in the CI service
   block. Small, but it is a security-relevant change to a serving-path dependency.
8. **Writes are async tasks.** `?refresh=true` becomes "poll `/tasks/{uid}`". That
   touches `ads_indexer.ex`, both mix tasks, `test/support/opensearch_test_helper.ex`
   and `pipeline_smoke_test.exs`, all of which assume read-your-writes.
9. **Filter semantics on arrays are not obviously equivalent** (R3) and must be proven
   with tests, not assumed.
10. **License.** Meilisearch server is AGPL-3.0; OpenSearch is Apache-2.0. Mora is only
    the *client* (HTTP), so there is no linking obligation — but if Mora is ever resold
    as a managed service, someone will ask the question, and it is cheaper to answer it
    now than later.
11. **It forecloses plausible roadmap items.** Percolators ("which ads target this user
    segment"), aggregations for campaign reporting, and vector/kNN recall for semantic
    matching are all natural ad-server extensions and all trivial in OpenSearch. Keeping
    OpenSearch keeps the option open at no cost; Meilisearch closes it.

---

## 5. Effort

**4–6 days**, and this time roughly *net-positive* LOC, because the alias machinery and
the mapping gymnastics are being deleted:

| Piece | Size | Note |
|---|---|---|
| `Mora.Meili` client (health, search, index mgmt, task wait) | new, ~120 loc | replaces `lib/mora/opensearch.ex` (5 lines) — this is the new cost |
| `MeilisearchSearcher` (R1, R2, R4) + filter-string builder | rewrite of `opensearch_searcher.ex` (133 loc) | simpler output, similar size |
| `QueryBuilder` (R3) → filter strings | rewrite of `query_builder.ex` (81 loc) | the `custom_query` branch is the design question |
| `GeneralAdsIndex` (R7) + `mora.reindex_ads` | **redesign** of 230 + 69 loc | the real risk |
| `AdsProjector` | unchanged | documents are already flat maps |
| Config / compose / CI / `.env` | ~1 hour | plus a new master key |
| Tests (4 files, 550 loc) | rewrite | the smoke test's read-your-writes assumptions need rework |

## 6. Recommendation

**Do not do this as a search-engine swap. Do it only if the driver is footprint, and
then only after §7.**

- If the pain is "OpenSearch is heavy in dev and CI", the cheap fix is *not* a new
  engine: drop `bootstrap.memory_lock` + the `memlock`/`nofile` ulimits from the CI
  service and the compose container (they are only there because ES wants them; a
  single-node dev index does not), and share one container between test stages. That
  buys most of the win for an afternoon.
- If you do proceed, the honest trade is: **give up verified zero-downtime reindexing
  and the `custom_query` escape hatch, in exchange for ~250 MB less RAM and a faster
  `docker compose up`.** That is a reasonable trade below Phase-5 scale and a bad one
  above it. Whichever way you go, re-run the 40-concurrent-serve reindex verification
  (`docs/roadmap.md`, Phase 5) against the new design — that test is the thing that
  would catch a regression here, and it exists because the alias design was verified
  that way.

## 7. The third option: drop the search engine entirely

Worth naming, because the query surface here is so narrow it may not justify *any*
second datastore:

- The four mandatory filters are **exact string equality** on `status`, `adp_id`,
  `objective`, `slots` → a B-tree index each, or one composite.
- `slots` is "array contains any of" → a GIN index over `jsonb` handles
  containment natively.
- `keywords` is a small `text[]` per creative → GIN + `?|` for "any of these words".
- The cap is 1000 rows, batch size 80, and the result feeds an auction, not a report.

A `mora_ad_recall` projection table (or a materialized view over
`ad_ad`⋈`ad_campaign`⋈`ad_creative`) with those three indexes would satisfy R1-R4, R6
and R9 natively, with real transactions and **no reindex step at all** — R7 and R8
evaporate because there is no second copy to keep in sync. What it does not give you is
R4's relevance ranking (or R5's DSL, which is arguably a liability anyway).

That is a bigger architectural statement than "swap one engine for another", which is
why it is a note here rather than the recommendation. But if the honest answer to "do
we need a search engine" is "not yet", the footprint argument for Meilisearch largely
disappears too.

---

## Appendix — verifying the claims above

```bash
rg "aggs|highlight|script_fields|knn|percolate" lib/recall          # → empty: the surface is tiny
rg -n "search_after|minimum_should_match|@sort" lib/recall           # R2, R6
rg -n "custom_query" lib/ docs/                                      # R5: public API
rg -n "swap_alias|current|prune_orphans" lib/recall lib/mix/tasks   # R7
rg -n "dynamic: false|enabled: false" lib/recall/general_ads_index.ex # R8
rg -n "OPENSEARCH|memlock|Xmx" docker-compose.yml .github/workflows  # footprint
rg -n "get_recall_max_results|_default_max_results" lib/recall       # the 1000 ceiling
```
