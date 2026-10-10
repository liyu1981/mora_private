# Mora

An ad server: a real ad is served from real data end to end, spend is enforced by an
authoritative Postgres ledger, and the tracking pixel is off the request path.
See [docs/README.md](docs/README.md) for the full picture and
[docs/architecture.md](docs/architecture.md) for how the pipeline is wired.

## Prerequisites

- Erlang/OTP 27.3.4.15 and Elixir 1.20.4, pinned in `.tool-versions` (asdf/rtx pick these up)
- Docker, for the infrastructure in `docker-compose.yml`: Postgres, ClickHouse,
  Redis, OpenSearch, Kafka

## Dev setup

From a fresh checkout:

```bash
docker compose up -d      # postgres, clickhouse, redis, opensearch, kafka

mix setup                 # deps, both databases (postgres + clickhouse) created and
                          # migrated, dev seeds, tailwind/esbuild

mix mora.bootstrap        # redis runtime context that recall/auction read
mix mora.index_ads        # project the seeded ads into the OpenSearch index
```

Then start the server:

```bash
mix phx.server
```

In development the server binds `0.0.0.0:8400`, so it is reachable from other
machines on the network. Note that `/swaggerui` and `/dev/dashboard` are
unauthenticated — dev only.

If you skip `mix mora.bootstrap` or `mix mora.index_ads`, serving fails in a way
that looks like a bug: recall returns nothing, and a CPC/CPA bid hard-raises on a
missing Redis key. Those two steps feed the stores the serving path reads but does
not produce.

### Later migrations

`ecto_repos` lists both `Mora.Repo` (Postgres) and `Mora.ChRepo` (ClickHouse), so
the bare task migrates both:

```bash
mix ecto.migrate                        # both databases
mix ecto.migrate -r Mora.Repo           # postgres only
mix ecto.migrate -r Mora.ChRepo         # clickhouse only
```

## Try it

Serve an ad (this returns a rendered creative with signed impression/click URLs;
firing the impression URL writes a row to ClickHouse):

```bash
curl -X POST localhost:8400/api/ad_serve \
  -H "authorization: Bearer $(mix run -e 'IO.puts MoraApi.Common.ApiToken.build_dev_token(%{adp_id: "adp_dev", source_id: "local"})')" \
  -H 'content-type: application/json' \
  -d '{"objective":"reach","recall":{"type":"keyword","expr":"iphone"},"slots":["slot1"],"user_id":"user_male_20"}'
```

Manage campaigns and read metrics through the ads manager
([docs/ads-manager-plan.md](docs/ads-manager-plan.md)), with the same kind of token:

```bash
TOKEN=$(mix run -e 'IO.puts MoraApi.Common.ApiToken.build_dev_token(%{adp_id: "adp_dev", source_id: "local"})')

curl -H "authorization: Bearer $TOKEN" localhost:8400/api/v1/campaigns
curl -H "authorization: Bearer $TOKEN" localhost:8400/api/v1/metrics/summary
```

Or use the browser UI at `http://localhost:8400/manager` — a dashboard with spend,
delivery and budget utilization over a 7/30/90-day window, plus full
campaign/ad/creative/account management: create and edit ads with a fixed or paced
bid, build campaign targeting with the audience form (or raw JSON), and pause or
resume delivery inline. It logs in with the publisher id and the dev password from
`config/dev.exs` (`dev`); in production the password comes from
`MORA_MANAGER_PASSWORD` and login is disabled when it is unset.

The **test drive** at `/manager/test-drive` runs the real auction against your
live data: set the slots, objective, recall terms and an audience profile, run it,
and see the funnel — who was recalled, who could bid, who passed the budget
filter, who won — and which candidates dropped out at each stage. With
**Fire tracking** on, it fires the signed impression and click pixels over HTTP
against this endpoint (the full path a browser takes) and reports what the ledger
and the analytics copy recorded, with a re-check for the asynchronous consumer.
Reserving budget and firing tracking are opt-in, and the page says what each does
before you turn it on.

The manager reports two families of numbers, and keeps them apart:

- **Ledger metrics** (`/api/v1/metrics/...`) — spend and paid events from the
  authoritative Postgres ledger. Exactly consistent with what was billed.
- **Delivery metrics** (`/api/v1/metrics/delivery/...`) — fired events from the
  ClickHouse analytics copy, including the ones that never became spend.
  Eventually consistent (`consistent: false`), truncated to the 180-day retention
  (`truncated: true`), and unavailable on a serving-only node (503 — they need the
  pixel path's ClickHouse; run that node as `MORA_RELEASE_MODE=all`).

Health probes (no credential):

```bash
curl localhost:8400/api/health/live
curl localhost:8400/api/health/ready
```

## Release modes

`MORA_RELEASE_MODE` splits the two paths into independent nodes of the same image,
so each can be deployed and scaled on its own:

```bash
MORA_RELEASE_MODE=serving   # the auction; Postgres, OpenSearch, Redis. No Kafka or
                            # ClickHouse, so an event outage cannot stop ad serving
MORA_RELEASE_MODE=pixel     # the pixel endpoint, consumer, sweeper, feedback loop.
                            # No OpenSearch; it never recalls
```

Default is `all`. Routes outside the role answer 404 before authentication, and
readiness is gated only on the dependencies that role actually has. See
[docs/architecture.md](docs/architecture.md#release-modes).

## Tests and checks

The test suite needs the infrastructure running (`docker compose up -d`):

```bash
mix test                  # full suite; also runs pending migrations first
mix credo --strict        # linter; needs credo >= 1.7.12 — 1.7.11 crashes on Elixir 1.20
mix format                # formatter; run before committing
```

`mix test` starts Postgres via the alias but expects ClickHouse, Redis and
OpenSearch to already be up from docker compose.

## Production build

Every credential is read from the environment in production; see `.env.example`.
A release builds and boots with:

```bash
MIX_ENV=prod mix release --overwrite
_build/prod/rel/mora/bin/mora start
```

## Docs

| Doc | Contents |
|---|---|
| [docs/README.md](docs/README.md) | Index, status, bring-up commands |
| [docs/architecture.md](docs/architecture.md) | How the system is put together |
| [docs/audit.md](docs/audit.md) | Gap analysis |
| [docs/roadmap.md](docs/roadmap.md) | Phased plan; phases 0–4 complete |
| [docs/ads-manager-plan.md](docs/ads-manager-plan.md) | Campaign management + metrics API |
