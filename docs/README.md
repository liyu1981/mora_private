# Mora Documentation

Internal engineering docs for the Mora ad server.

| Doc | Contents |
|---|---|
| [architecture.md](architecture.md) | What the system is, how the ad-serving pipeline is wired, data stores, API surface |
| [audit.md](audit.md) | Gap analysis — what's missing or broken, with file references |
| [roadmap.md](roadmap.md) | Phased plan to a usable, production-ready ad server |
| [ads-manager-plan.md](ads-manager-plan.md) | Proposed ads manager: campaign management API + metrics (Phase 6 candidate) |
| [creative-audience-ocpm-plan.md](creative-audience-ocpm-plan.md) | Proposed plan: typed creative formats, audience categories (attributes + segments), and OCPM pricing |

## Settled architecture decisions

1. **The pixel / event path is split into its own service.** Ad serving and event ingest
   become separate umbrella apps (`mora`, `mora_pixel`) over a shared `mora_core`, with
   Kafka carrying events from the pixel producer to the consumer that writes the
   analytics copy. See [roadmap.md D1](roadmap.md#d1-split-the-pixel-and-event-path-into-its-own-service).
2. **Postgres is the authoritative budget ledger.** ClickHouse holds an analytics copy
   only and is never read for a budget decision. See
   [roadmap.md D2](roadmap.md#d2-postgres-is-the-authoritative-budget-ledger).

## Status

Mora is **mid-build**, but **phases 0–2 and 4 are complete, and phase 3's behaviour
is**: the pipeline serves a real ad from real data end to end, spend is enforced by an
authoritative ledger, the tracking pixel is off the request path, and the release builds,
boots and is covered by CI.

What works today (verified against Postgres, ClickHouse, Redis and OpenSearch):

```bash
docker compose up -d
mix setup && mix ecto.create && mix ecto.migrate
mix run priv/repo/seeds.exs     # publisher -> account -> campaign -> creative -> ad -> user
mix mora.bootstrap              # seed the Redis context recall/auction require
mix mora.index_ads              # project the ads into the OpenSearch index
mix phx.server

curl -X POST localhost:8400/api/ad_serve \
  -H "authorization: Bearer $(mix run -e 'IO.puts MoraApi.Common.ApiToken.build_dev_token(%{adp_id: "adp_dev", source_id: "local"})')" \
  -H 'content-type: application/json' \
  -d '{"objective":"reach","recall":{"type":"keyword","expr":"iphone"},"slots":["slot1"],"user_id":"user_male_20"}'
```

This returns a rendered creative with a cost, a landing URL, and signed impression
and click tracking URLs; firing the impression URL records a row in ClickHouse.

The one deliberate omission is the umbrella extraction that would deploy the pixel path
as a separate service (phase 3, task 21) — see [roadmap.md](roadmap.md#phase-3-split-the-pixel-path).

## Running it

```bash
docker compose up -d                 # postgres, clickhouse, redis, opensearch, kafka
mix setup
mix ecto.create && mix ecto.migrate
mix run priv/repo/seeds.exs
mix mora.bootstrap                   # redis runtime context
mix mora.index_ads                   # project ads into the recall index
mix phx.server
```

Health: `GET /api/health/live` (liveness) and `GET /api/health/ready` (readiness, gated
on the dependencies that role actually has).

### Running the two paths as separate nodes

`MORA_RELEASE_MODE` splits the pixel path from the auction (see
[architecture.md](architecture.md#release-modes)):

```bash
MORA_RELEASE_MODE=serving   # the auction; Postgres, OpenSearch, Redis. No Kafka or
                            # ClickHouse, so an event outage cannot stop ad serving
MORA_RELEASE_MODE=pixel     # the pixel endpoint, consumer, sweeper, feedback loop.
                            # No OpenSearch; it never recalls
```

Two nodes of the same image, deployed and scaled independently. The serving node
reserves budget at auction time and the pixel node's consumer commits that hold when
the impression arrives — one Postgres transaction across two processes.

A release builds and boots:

```bash
MIX_ENV=prod mix release --overwrite
_build/prod/rel/mora/bin/mora start
```

The release also carries a script per role, so an orchestrator picks the role by
command instead of by env var — same binary, no compiled-in difference:

```bash
_build/prod/rel/mora/bin/start_auction   # MORA_RELEASE_MODE=serving
_build/prod/rel/mora/bin/start_pixel     # MORA_RELEASE_MODE=pixel
_build/prod/rel/mora/bin/server          # MORA_RELEASE_MODE=all (the default)
```

Scale the auction by running more `start_auction` instances against the same
Postgres, Redis and OpenSearch; there is no node-to-node coordination to configure.

Every credential is read from the environment in production; see
[.env.example](../.env.example).

### Toolchain

`.tool-versions` pins Erlang/OTP 27.3.4.15 and Elixir 1.20.4.

`mix credo` requires credo >= 1.7.12 under Elixir 1.20; 1.7.11 crashes on any sigil
(`Credo.Code.Token.position/1` FunctionClauseError).

## Quick reference

```bash
# bring up dependencies
docker compose up -d

# create/seed schema (both databases: postgres + clickhouse)
mix setup
mix ecto.create && mix ecto.migrate          # both repos; or -r Mora.ChRepo for one

# dev data and the two things the serving path reads but does not produce
mix run priv/repo/seeds.exs
mix mora.bootstrap                           # redis runtime context
mix mora.index_ads                           # project ads into the ads index
```

The dev server binds `0.0.0.0:8400`, so it is reachable from other machines on the
network. Note that also exposes `/swaggerui` and `/dev/dashboard`, neither of which is
authenticated — dev only.

> Note: the commands above reflect the **current** single-app layout. After
> [Phase 3](roadmap.md#phase-3-split-the-pixel-path) this becomes an umbrella
> and the commands are namespaced per app.
