# Mora Architecture

## What Mora is

An ad-tech / RTB (real-time bidding) backend written in Elixir with Phoenix. It implements
an ad-serving pipeline: it recalls candidate ads from OpenSearch, filters them by
audience, plans bids with budget pacing, runs an auction to select winners, and tracks
conversion events (impressions / clicks / actions) in ClickHouse for feedback into
bidding.

- App: `:mora` v0.1.0, Elixir `~> 1.15`, Phoenix `~> 1.7.18`
- Repo: `git@github.com:liyu1981/mora_private.git`
- Size: ~4,100 LOC in `lib/`, ~2,000 LOC in `test/`
- Branch: `master` (single branch, ~30 commits of incremental feature work)

---

## The ad-serving pipeline

The single entry point is `POST /api/ad_serve` in
`lib/mora_api/controllers/ad_serve.ex:53`. It builds a `pipeline` map and threads it
through three stages:

```
Recall.recall_ads/1  →  Bidding.place_bids/1  →  Auction.do_auction/1
```

The whole pipeline is data-in / data-out on a single map, with no GenServer involvement
(see [dead code](#dead-code-and-config-debt) — the GenServer pools are not in this path).

### 1. Recall — `lib/recall/`

| Module | Role |
|---|---|
| `Mora.Recall` | Dispatch on the `recall` spec: `keyword`, `category`, or raw `custom_query` |
| `Mora.Recall.QueryBuilder` | Compiles a nested expression DSL (`%{and: [...]}`, `%{or: [...]}`, `%{not: ...}`) into an OpenSearch bool query |
| `Mora.Recall.OpensearchSearcher` | Adds mandatory filters (status, `adp_id`, objective, slots) and executes the search via `Snap` |
| `Mora.Recall.GeneralSearcher` | Pages through results using a `batch_size` read from Redis; validates recalled IDs are `:active` in Postgres |
| `Mora.Recall.AudienceFilter` | Evaluates targeting expressions against a user profile |
| `Mora.Recall.AudienceUserContext` | Loads user attributes from `ad_users` and builds the evaluation context |
| `Mora.Recall.RuntimeParams` | Reads `mora:recall:batch_size` from Redis |
| `Mora.Common.Expression` | Generic expression evaluator (`and` / `or` / `not` / `{fn_name, args}`) with attribute-compilation support |

Recall types:
- `keyword` → `{"match": {"keywords": <expr>}}`
- `category` → `{"term": {"categories": <expr>}}`
- `custom_query` → passed through verbatim

#### Shared contracts

Two modules exist because the same names or rules are needed in several places, and a
divergence between them is silent:

- `Mora.Auction.Contract` — the canonical internal ad shape. Recall projects hits into
  it; Bidding, Auction and Render consume it.
- `Mora.Signal.Event` — the tracking event wire format. `Mora.Render` builds it, the
  pixel sends it, `Mora.Signal.Consumer` reads it and `Mora.Tracking` signs it. The
  field names used to be literals repeated across all four.
- `Mora.Budget.Money` — micros conversion. Money is stored as integer micros; the
  conversion has had three separate defects (a `Decimal` that read as zero, truncation
  that made a bid free, float drift over a long day) and now has one home and a test.

### 2. Bidding — `lib/bidding/`

| Module | Role |
|---|---|
| `Mora.Bidding` | Maps every recalled ad through `Planner.plan/1` |
| `Mora.Bidding.Planner` | Produces a bid (`cpm` / `cpc` / `cpa`) from the ad's bidding spec |
| `Mora.Bidding.Pacing` | Scales the bid by `expected_spent / actual_spent` so budgets burn evenly over the campaign window |
| `Mora.Measurement.Ad` | **Stub** — returns hardcoded constants (see [audit A5](audit.md#a5-morameasurementad-is-entirely-stubbed)) |
| `Mora.Auction.Context` | Reads per-bid and system CTR/CVR/adjustment from Redis |
| `Mora.Auction.BidCalculator` | Pure functions: `cpc/ctr → cpm`, `cpa/(ctr·cvr) → cpm`, bid adjustment |

### 3. Auction — `lib/auction/`

| Module | Role |
|---|---|
| `Mora.Auction` | Normalizes all bids to eCPM, then dispatches by auction type |
| `Mora.Auction.Algorithm.GSP` | Generalized second price — sorts by eCPM desc, winner pays next-highest bid, capped at slot count |
| `Mora.Auction.Algorithm.VCG` | VCG; degenerates to GSP for a single slot; pads with placeholder bids when slots outnumber bids |
| `Mora.Auction.AuctionServer` | poolboy pool (5 + 2 overflow) of auction workers — **not in the serving path** |
| `Mora.Auction.AuctionServerWorker` | GenServer wrapper around GSP/VCG — **not in the serving path** |
| `Mora.Auction.SlotWeightGenerator` | Linear and logarithmic (1/2^(i-1)) slot position weights — **never called** |
| `Mora.Auction.Types` | `@type` definitions for bids, slots, requests, results |

### Events / measurement — `lib/signal/`, `lib/measurement/`

- `GET|POST /api/event` writes `SignalCxr` rows (impression / click / action) to
  **ClickHouse** and returns a hardcoded 1×1 transparent PNG tracking pixel.
- `Mora.Signal.Cxr` — a GenServer that also computes CTR and CVR per
  `(adp_id, target_id)`, intended to feed back into `Auction.Context`.
- `Mora.Signal.Cxr.CxrServer` — poolboy pool wrapping the above. **Neither is called
  from any controller.**

---

## API surface

Two routers are mounted on a single endpoint.

### `MoraWeb.Router` — `lib/mora_web/router.ex`

| Path | Purpose |
|---|---|
| `/` | Home page (stock Phoenix splash) |
| `/swaggerui` | OpenApiSpex Swagger UI |
| `/api/*` | Forwards to `MoraApi.Router` |
| `/dev/dashboard` | LiveDashboard (dev only) |
| `/dev/mailbox` | Swoosh mailbox preview (dev only) |

### `MoraApi.Router` — `lib/mora_api/router.ex`

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/hello` | Health-ish stub |
| `GET` `POST` | `/api/event` | Event / tracking pixel |
| `POST` | `/api/ad_serve` | **Main ad-serving endpoint** |
| `GET` | `/api/spec/openapi` | OpenAPI spec document |
| `*` | `/*path` | JSON 404 fallback |

Full OpenApiSpex specs are defined with request-body validation via
`OpenApiSpex.Plug.CastAndValidate`. Spec modules live in
`lib/mora_api/controllers/*_schemas.ex` and are merged in `lib/mora_api/api_spec.ex`.

### Authentication

`lib/mora_api/plugs/auth.ex` + `lib/mora_api/common/api_token.ex`

Bearer tokens are opaque and self-describing:

```
CBOR encode → gzip → AES-GCM encrypt (Cloak) → base64url (unpadded)
```

The decoded payload carries `adp_id` and `source_id`, which `MoraApi.Plugs.Auth` assigns
onto the conn. Controllers read them via `MoraApi.Common.ApiUtil.try_get_auth_params/2`
and use them to scope every query — i.e. **multi-tenancy is by publisher**, with no
plaintext credentials anywhere. The stale `# TODO: add more validation logic here`
comment in the plug is misleading; `validate_token/1` is in fact called.

---

## Data stores

| Store | Port | Purpose |
|---|---|---|
| **Postgres** | 54320 | `ad_publisher` → `ad_account` → `ad_campaign` → `ad_creative` → `ad_ad` hierarchy; `ad_users` profiles. Flexible specs stored as `:map` columns (Postgres `jsonb`): `placement`, `audience_target`, `creative_spec`, `landing_spec`, `budget`, `schedule`. |
| **ClickHouse** | 8123 | `signal_cxr` — MergeTree event log, `order_by: tuple()` (⚠ see audit), partitioned by nothing |
| **OpenSearch** | 9200 | `mora_general_ads_index` — ad recall documents, `_id` = `ad_ad_id` |
| **Redis** | 6379 | Runtime params and per-bid context: `mora:recall:batch_size`, `ae_system_ctr_0`, `ae_system_cvr_0`, `ae_bid_ctr_<id>`, `ae_bid_cvr_<id>`, `ae_bid_adjustment_<id>` |
| **Kafka** | 9092 | Configured for a `Mora.Pulse` consumer (Broadway) — **not implemented** |

`docker-compose.yml` brings up all five. ClickHouse server config lives in
`scripts/clickhouse/`, topic creation in `scripts/kafka/ensure-topic.sh`.

### Postgres schema

```
ad_publisher (adp_id PK, name, description, enabled)
└── ad_account (ad_account_id PK, adp_id FK, name, status, currency, timezone)
    └── ad_campaign (ad_campaign_id PK, adp_id, ad_account_id, name,
                     objective, status, placement jsonb, audience_target jsonb)
        └── ad_ad (ad_ad_id PK, cid FK, adp_id, status, landing_spec jsonb,
                   budget jsonb, cost_model int, schedule jsonb, creative_id FK)
            └── ad_creative (ad_creative_id PK, adp_id, ad_account_id,
                             name, status, creative_spec jsonb)

ad_users (adp_id PK, user_id PK, age_min, age_max, gender, location,
          language, device_type, os, browser)
```

### OpenSearch mapping

`mora_general_ads_index` (`lib/mora/opensearch.ex:8`), `_id` = `ad_ad_id`:

| Field | Type |
|---|---|
| `adp_id` | keyword |
| `ad_campaign_id` | keyword |
| `objective` | keyword (inherited from campaign) |
| `slots` | keyword (may be derived from placement) |
| `status` | keyword (combined campaign/ad status) |
| `placement` | object |
| `audience_target` | object |
| `landing_spec` | object |

---

## Release modes

Mora ships one release that runs two roles, selected by `MORA_RELEASE_MODE`. This is
how the pixel path is deployed separately from the auction (see
[roadmap.md D1](roadmap.md#d1-split-the-pixel-and-event-path-into-its-own-service)):

| Role | Starts | Refuses |
|---|---|---|
| `serving` | Vault, Registry, Redix, Repo, OpenSearch, Phoenix | `/api/event` |
| `pixel` | Vault, Registry, Redix, Repo, ChRepo, Producer, Consumer, Sweeper, Feedback, Phoenix | `/api/ad_serve` |
| `all` | everything (the local default) | nothing |

The independence is deliberate, not incidental: a serving node **does not start** a Kafka
consumer or a ClickHouse repository, so an event pipeline outage cannot take ad serving
down, and a pixel node does not start OpenSearch because it never recalls.

Three places implement it:

- `Mora.ReleaseMode` — resolves the role and validates the configured value, so an
  unknown mode fails loudly instead of half-running
- `Mora.Application` — conditions the supervision tree on the role
- `MoraApi.Plugs.ReleaseScope` — 404s a route outside the role. It runs *before*
  authentication, so the refusal is independent of credentials and a token is not
  decrypted to find out
- `Mora.Health` — gates readiness on the dependencies that role actually has

The budget ledger is what makes the split interesting: the **serving** node reserves at
auction time, and the **pixel** node's consumer commits that hold when the impression
arrives. One Postgres transaction, two processes. Verified:

| stage | spent | reserved |
|---|---|---|
| baseline | 10.0 | 2.5 |
| serve on the serving node | 10.0 | 5.0 |
| pixel fired at the pixel node | 12.5 | 2.5 |

## Supervision tree

`lib/mora/application.ex:12-35`

```
Mora.Supervisor (one_for_one)
├── Mora.Vault                          # Cloak, AES-GCM field encryption
├── Registry (Mora.Registry)
├── Mora.Redix                          # poolboy pool of Redix clients
├── Mora.Repo                           # Postgres
├── Mora.ChRepo                         # ClickHouse
├── Mora.Auction.AuctionServer          # poolboy pool (5+2) — unused by serving path
├── Mora.Signal.Cxr.CxrServer            # poolboy pool (5+2) — unused by controllers
├── Mora.OpenSearch                     # Snap.Cluster
├── DNSCluster
├── Phoenix.PubSub (Mora.PubSub)
├── Finch (Mora.Finch)
├── MoraWeb.Telemetry
└── MoraWeb.Endpoint                    # Bandit
```

---

## Testing

28 test files, mirroring `lib/` 1:1. ExCoveralls and Credo are configured.

Test helpers in `test/support/`:
- `MoraApi.ConnCase` — builds a conn with content-type, checks out the PG sandbox
- `Mora.APITestHelper` — mints a valid bearer token for a given `adp_id` / `source_id`
- `Mora.ClickhouseTestHelper` — sandbox + truncate for ClickHouse tables
- `Mora.OpenSearchTestHelper` — creates/drops a scratch index
- `Mora.RuntimeParamsHelper` — seeds and cleans Redis recall params
- `Mora.Pulse.KafkaHelper` — creates a Kafka topic via shell script
- `Mora.DataCase`, `MoraWeb.ConnCase`, `Mora.UtilHelper`

Tests are **heavily mock-based** (`Mock`, `with_mocks/with_mock`). This is the root
cause of several bugs escaping to production — see
[audit § B](audit.md#b-correctness-bugs), where real-shaped data breaks code that the
hand-built test fixtures happen to satisfy.
