# Mora Documentation

Internal engineering docs for the Mora ad server.

| Doc | Contents |
|---|---|
| [architecture.md](architecture.md) | What the system is, how the ad-serving pipeline is wired, data stores, API surface |
| [audit.md](audit.md) | Gap analysis — what's missing or broken, with file references |
| [roadmap.md](roadmap.md) | Phased plan to a usable, production-ready ad server |

## Settled architecture decisions

1. **The pixel / event path is split into its own service.** Ad serving and event ingest
   become separate umbrella apps (`mora`, `mora_pixel`) over a shared `mora_core`, with
   Kafka carrying events from the pixel producer to the consumer that writes the
   analytics copy. See [roadmap.md D1](roadmap.md#d1-split-the-pixel-and-event-path-into-its-own-service).
2. **Postgres is the authoritative budget ledger.** ClickHouse holds an analytics copy
   only and is never read for a budget decision. See
   [roadmap.md D2](roadmap.md#d2-postgres-is-the-authoritative-budget-ledger).

## Status

Mora is **mid-build**, but **Phase 0 of the roadmap is complete**: the pipeline now
serves a real ad from real data, end to end.

What works today (verified against Postgres, ClickHouse, Redis and OpenSearch):

```bash
docker compose up -d
mix setup && mix ecto.create && mix ecto.migrate
mix run priv/repo/seeds.exs     # publisher -> account -> campaign -> creative -> ad -> user
mix mora.bootstrap              # seed the Redis context recall/auction require
mix mora.index_ads              # project the ads into the OpenSearch index
mix phx.server

curl -X POST localhost:4000/api/ad_serve \
  -H "authorization: Bearer $(mix run -e 'IO.puts MoraApi.Common.ApiToken.build_dev_token(%{adp_id: "adp_dev", source_id: "local"})')" \
  -H 'content-type: application/json' \
  -d '{"objective":"reach","recall":{"type":"keyword","expr":"iphone"},"slots":["slot1"],"user_id":"user_male_20"}'
```

This returns a rendered creative with a cost, a landing URL, and signed impression
and click tracking URLs; firing the impression URL records a row in ClickHouse.

The remaining blockers are budget enforcement (Phase 2) and the pixel service split
(Phase 3) — see [roadmap.md](roadmap.md).

### Toolchain

`.tool-versions` pins Erlang/OTP 27.3.4.15 and Elixir 1.20.4.

`mix credo` requires credo >= 1.7.12 under Elixir 1.20; 1.7.11 crashes on any sigil
(`Credo.Code.Token.position/1` FunctionClauseError).

## Quick reference

```bash
# bring up dependencies
docker compose up -d

# create/seed schema
mix setup
mix ecto.create && mix ecto.migrate          # postgres
mix ch.create && mix ch.migrate             # clickhouse

# dev data and the two things the serving path reads but does not produce
mix run priv/repo/seeds.exs
mix mora.bootstrap                           # redis runtime context
mix mora.index_ads                           # project ads into the ads index
```

Swagger UI is served at `/swaggerui` once `mix phx.server` is running.

> Note: the commands above reflect the **current** single-app layout. After
> [Phase 3](roadmap.md#phase-3-split-the-pixel-path) this becomes an umbrella
> and the commands are namespaced per app.
