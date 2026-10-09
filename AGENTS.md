# AGENTS.md

Working notes for coding agents (and humans) working in this repository.

## Git rules

### 1. Never commit unless asked

Do not run `git commit` on your own initiative — not after finishing a task, not
because "the work is done", not to "keep the tree clean".

Commit **only** when the user explicitly asks for it (e.g. "commit this", "commit your
changes", "commit and push").

When asked to commit:

- Make **one** commit covering the changes discussed.
- Then stop and report what was committed (branch, short hash, title, files changed).
- Go back to **waiting for the next instruction**. Do not continue working, do not
  start a follow-up task, and do not amend or add further commits unprompted.

If the working tree contains changes unrelated to what was asked about, do not
silently sweep them into the commit — mention them and ask.

### 2. Commit message format

Every commit message has two parts:

- **Title** — one line, concise, imperative mood, no trailing period.
  Maximum ~72 characters.
- **Body** — the detail: what changed and *why*. Use a blank line between title and
  body, and wrap lines at ~72 characters.

Bullet lists are fine in the body. Explain the reasoning and the consequences, not a
restatement of the diff — the diff is already in the commit.

```
add authoritative budget ledger with reserve/commit

Impressions now reserve budget at auction time and commit it on the
impression event, so concurrent serves cannot overspend a campaign's
daily cap. The old path read spend from a stubbed function that always
returned the same constant, which made pacing a no-op.

- new tables: ad_budget, ad_budget_daily_cap, ad_spend_ledger,
  ad_spend_reservation
- Mora.Measurement.Ad now queries the ledger instead of returning
  hardcoded values
- stale reservations are swept by a periodic task

The ledger is authoritative in Postgres; ClickHouse keeps an analytics
copy only and is never read for a budget decision.
```

Avoid messages like `update code`, `fixes`, `wip`, or `stuff`.

## Repo conventions

- `mix test` — full suite. Needs the infra from `docker compose up -d`; see
  `docs/README.md` for the full bring-up sequence.
- `mix credo --strict` — linter. Requires credo >= 1.7.12 on Elixir 1.20; older
  versions crash on sigils.
- `mix format` before committing.

## Design docs

`docs/` holds the current picture of the system and the plan for it:

| Doc | Contents |
|---|---|
| [docs/README.md](docs/README.md) | Index, status, bring-up commands |
| [docs/architecture.md](docs/architecture.md) | How the system is put together |
| [docs/audit.md](docs/audit.md) | Gap analysis, with a Progress table |
| [docs/roadmap.md](docs/roadmap.md) | Phased plan; Phase 0 is complete |
| [docs/ads-manager-plan.md](docs/ads-manager-plan.md) | Proposed plan: campaign management API + metrics (Phase 6 candidate) |

Read `docs/roadmap.md` before starting work on anything not already done — it records
why the remaining phases are ordered the way they are.
