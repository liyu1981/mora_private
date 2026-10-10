# Replacing Kafka with a Redis queue: feasibility

**Question:** can `mora.signal.cxr` (brod producer + `broadway_kafka` consumer) be
replaced by a Redis-backed queue, with no loss of the guarantees the tracking path
currently relies on?

**Verdict: yes, feasible, with four conditions.** Redis **Streams** (not lists) cover
every guarantee actually in use here, because this codebase uses a *narrow* slice of
Kafka: one topic, one consumer group, at-least-once, per-publisher ordering, and a
message coordinate used as a dedup id. There is no replay tooling, no exactly-once
transaction, no multi-topic stream, and no external consumer. The blocker is not the
API surface — it is that **the queue would share a single-threaded, currently
64 MB-capped Redis instance with the auction's hot-path context reads**, and that
Redis holds a backlog in RAM where Kafka holds it on disk.

---

## 1. What Kafka is actually being used for

Five requirements, all of them real, all of them from the code:

| # | Requirement | Where it lives |
|---|---|---|
| R1 | Decouple the pixel request path from the sinks — the `<img src>` must not wait on a ClickHouse insert or a PG ledger commit | `lib/mora_api/controllers/event.ex:80` (`:ok = Producer.publish(event)`), `lib/signal/producer.ex` |
| R2 | At-least-once delivery, acknowledged only after both sinks are written | `lib/signal/consumer.ex` — `config: [:all]`, `offset: :committed` |
| R3 | Per-publisher ordering: "partitioning by publisher keeps one publisher's events ordered, which matters when reconciling a budget ledger" | `producer.ex` `partition/2` (`:erlang.phash2(adp_id, count)`), `event_key/1` (`target_id`) |
| R4 | A consumer group shared across instances, with rebalance and post-crash redelivery | `consumer.ex` `group_id/1` = `"mora_signal_consumer"`, `concurrency: schedulers_online` |
| R5 | A stable message coordinate used as the analytics dedup id, so a redelivery overwrites instead of duplicating | `consumer.ex` `event_id/1` → `"#{topic}:#{partition}:#{offset}"` |

Plus one property that is *not* a Kafka feature but is bought by it: **burst
absorption**. If ClickHouse stalls, the consumer lags and the backlog grows while
pixels keep returning 200. That is the whole reason the split exists
(`docs/roadmap.md`, Phase 3).

Note what is deliberately *not* required, and this is what makes the swap viable:
the money path is already protected in Postgres, not by the broker.
`Mora.Budget.commit/1` only charges a reservation while it is still `:reserved`
(`lib/budget.ex:184-215`), so **a duplicate delivery cannot double-charge regardless
of what the queue guarantees.** The queue only has to be at-least-once.

---

## 2. Blast radius

Small, and worth stating precisely. `rg -i kafka` outside `deps/`/`_build/`:

**Production code (7 files)**
- `lib/signal/producer.ex` — brod client, `produce_sync/5`, reconnect loop
- `lib/signal/consumer.ex` — Broadway pipeline over `BroadwayKafka.Producer`
- `lib/signal/event.ex` — the wire contract, one comment mentions the crossing
- `lib/mora/application.ex` — supervises `Mora.Signal.Producer` / `Signal.Supervisor`
- `lib/health.ex` — `check_kafka/0`, an *optional* pixel-mode readiness check
- `lib/release_mode.ex`, `lib/mora_api/plugs/release_scope.ex` — comments only
- `lib/mora_api/controllers/event.ex` — one comment; calls `Producer.publish/1`

**Config/infra:** `config/config.exs`, `config/runtime.exs` (`KAFKA_HOSTS`,
`KAFKA_TOPIC`, `KAFKA_PARTITIONS`, `KAFKA_CONSUMER_CONCURRENCY`), `mix.exs`
(`broadway_kafka`, plus `brod`/`kafka_protocol` transitively), `docker-compose.yml`
(~20 lines of KRaft env), `.github/workflows/ci-workflows.yml` (a Kafka service, a
health-wait, and a `scripts/kafka/ensure-topic.sh` retry loop), `scripts/kafka/ensure-topic.sh`,
`test/support/kafka_helper.ex`.

**Tests:** `test/signal/producer_test.exs`, `test/signal/consumer_test.exs`,
`test/mora_api/controllers/event_test.exs`.

There is **no schema, no migration, and no other module** that knows Kafka exists.
The seam is exactly two modules: `Mora.Signal.Producer.publish/1` and
`Mora.Signal.Consumer`. Nothing else in `lib/` produces or consumes events.

---

## 3. Redis Streams maps onto the requirements

| Req | Kafka today | Redis Streams equivalent | Gap |
|---|---|---|---|
| R1 | `brod.produce_sync/5` | `XADD mora:signal:* * payload <json>` | none |
| R2 | consumer-group offsets, `acks: :all` | `XREADGROUP` + `XACK` **after** both sinks return `:ok` | **you must write this.** Today `handle_message/3` returns `message` unconditionally — Broadway acks on return. The Streams consumer must not ack on the malformed-message path, or poison messages loop forever; it needs a dead-letter stream instead. |
| R3 | partition by `phash2(adp_id)`, key `target_id` | **N sharded streams** `mora:signal:0..N-1`, one consumer group per shard, `XADD` routed by the same `phash2` | Doable, but a single stream with one consumer group gives *no* per-publisher ordering — messages are dispatched round-robin to parallel consumers. Sharding is mandatory, not optional. |
| R4 | librdkafka rebalance + `XCLAIM`-equivalent | `XAUTOCLAIM` on boot for the pending entries list | **you must write this.** Idle-consumer crash recovery currently comes free from the client library. |
| R5 | `topic:partition:offset` | `XADD` returns `<ms>-<seq>`, stable across redelivery | Cleaner than today, actually — one id instead of three coordinates. `event_id/1` and its test collapse. |
| burst | disk-backed log, retention by time/size | `MAXLEN ~` trim, or `XTRIM MINID` by age | **This is the real cost** — see below. |

`MIX` is not an option. Redis lists (`LPUSH`/`BRPOPLPUSH`) have no consumer groups, no
pending list, no redelivery and no message ids: reimplementing R2, R4 and R5 on lists
means writing a broker. Streams is the only sane target.

---

## 4. The four conditions

### C1 — A **dedicated** Redis instance for the stream, not the shared one

This is the strongest argument against the swap, and it is not about Kafka.

Redis is single-threaded. Today `Mora.Auction.Context` reads `ae_system_ctr_*` /
`ae_bid_ctr_*` **on the hot path of every serve and `raise`s when the key is missing**
(`lib/auction/context.ex:67,77`). A 500 from the auction is a revenue outage. Putting
`XADD` on the request path into the same instance means a slow `XADD`, a large
`XTRIM`, or a `BGSAVE` fork stall adds latency to the auction's context reads. Today
the request path's queue dependency (`brod`) is a *separate process on a separate host*
and cannot touch Redis; that isolation would be lost.

So: `mora:signal:*` on its own Redis, with its own connection pool, and the existing
`Mora.Redix` left as-is. This partially offsets the "one less system" win — you are
trading a JVM broker for a second Redis node, not for nothing.

### C2 — `appendonly yes` + `maxmemory-policy noeviction` + a sized memory budget

The compose file has **no** `appendonly`, **no** `maxmemory`, **no**
`maxmemory-policy`, and a hard `deploy.resources.limits.memory: 64M` on the Redis
container. A queue must never be evicted, so `noeviction` is mandatory; with it, a
full instance makes `XADD` **fail**, which is survivable here (the producer already
logs and drops rather than failing the pixel) but must be a real capacity plan, not an
accident.

Sizing: at roughly 0.5 KB per event and a `MAXLEN` cap, N events of backlog cost
~N × 0.7 KB including stream-node overhead. 64 MB buys ~90k buffered events; 1 GB buys
~1.4M. For comparison, Kafka holds the same backlog on disk at a fraction of the cost
per byte. **Choose the retention window from the worst realistic ClickHouse outage
(30 min?), multiply by expected peak event rate, and set `MAXLEN` from that.**

### C3 — Sharded streams to preserve R3

`phash2(adp_id, N)` → stream `mora:signal:{i}`, one Broadway-free consumer process
per shard, N ≈ today's `KAFKA_PARTITIONS` (2). Preserves per-publisher ordering and
gives partial isolation between publishers. It does **not** give per-publisher
consumption fairness (a single shared group across shards still shares a worker pool),
so a noisy publisher can still add lag for others — narrower than Kafka's, not absent.

### C4 — Lag visibility, or this is a silent black hole

With Kafka, lag is a metric someone already knows how to read. With Streams, backlog
depth is `XLEN` / `XPENDING`. Emit it as a telemetry metric and alert on it, and keep
`Mora.Health`'s check (it is currently `optional`, which is the right call — a queue
outage must not take the pixel node out of rotation).

The existing answer to ingest loss is already in place and is the thing that makes
this whole class of change acceptable: `Mora.Budget.Sweeper` returns holds whose
impression never arrived, so a dropped event strands budget for at most the sweep
interval, it does not corrupt a ledger.

---

## 5. What you gain

- **Dev and CI get materially simpler.** The `kafka` service block in
  `docker-compose.yml` (~20 lines of KRaft configuration), the CI service + health
  wait + the 30 × 5 s `ensure-topic.sh` retry loop, and `test/support/kafka_helper.ex`
  (a shell script that hardcodes the container name `mora_private-kafka-1`) all go
  away. In tests, a stream is created with one `XADD` against a scratch key instead of
  a subprocess shell-out.
- **Fewer dependencies:** `broadway_kafka` drops; `brod` and `kafka_protocol` go with
  it. Compile and boot time improve. (Note `broadway` itself stays — it is the
  pipeline abstraction the consumer uses, and it has a `BroadwayRedis` adapter.)
- **A simpler idempotency story:** the `XADD` id *is* the dedup id, replacing the
  three-part `topic:partition:offset` string.
- **One fewer stateful system to secure, back up and page on** — modulo C1.

## 6. What you lose, and whether it matters here

| Loss | Matters? |
|---|---|
| Disk-backed backlog → RAM-backed | **Yes, at scale.** This is the real trade. Kafka decouples *ingest capacity* from *memory*. Below ~10k events/s with a bounded retention window, Redis is fine. |
| Single point of failure for ingest (no cross-shard replication) | Mitigated by C1 (dedicated instance) + the sweeper. A Sentinel/Cluster HA setup is a follow-on, not a blocker. |
| Cheap replay / ledger-dispute reconciliation | **The genuine operational regression.** Today you can re-read the retained topic to reconstruct what a publisher disputes. Mitigation that already exists: the ClickHouse copy is the replay source, and it is written in the same pass. Losing the topic means losing a forensic tool, not a capability. |
| Battle-tested redelivery | Real. R2 + R4 become ~80 lines you must get right, with a pending-entry leak and a `XAUTOCLAIM` loop that will never be exercised until the one time it matters. Mitigation: a test that kills a consumer mid-batch. |
| Per-publisher fairness | Narrowed, not eliminated (C3). |

---

## 7. Effort and shape of the change

Roughly **4–5 working days**, and net-negative LOC, because the *producer* is a
one-function diff while the *consumer* replaces a library's machinery with hand-written
machinery.

1. `Mora.Signal.Producer` — replace brod with `XADD` to the sharded stream, routed by
   the same `phash2`. Keep every existing degradation path (the `rescue`/`catch`/
   `{:error, _}` triple already returns `:ok`; a Redis outage behaves the same).
   `connected?/1` becomes a `PING` through the pool. ~half day.
2. `Mora.Signal.Consumer` — new module, `Broadway` with `BroadwayRedis` (or plain
   `Broadway.Demand` + `XREADGROUP` if you want the pending-list handling to be
   visible). Add `XAUTOCLAIM` on boot, `XACK` only on success, dead-letter stream,
   `event_id/1` from the stream id. ~2–3 days.
3. Config/infra — `SIGNAL_REDIS_*` env vars replacing `KAFKA_*`, a second redis
   service in compose with AOF + `noeviction`, CI service swap, delete
   `scripts/kafka/ensure-topic.sh` and `test/support/kafka_helper.ex`. ~half day.
4. Tests — port `producer_test.exs` (unreachable-broker degradation), rewrite
   `consumer_test.exs` around stream ids, add the mid-batch-crash redelivery test,
   add a lag/dead-letter test. ~1 day.
5. Docs — `architecture.md` (store table), `roadmap.md` (Phase 3/5 notes),
   `audit.md` (the "Kafka partitioning: done" row). ~half hour.

## 8. Recommendation

Do it, if the driver is dev/CI simplicity and one less JVM — that driver is real and
the code is a good fit, because this project never used Kafka's hard parts.

Keep Kafka if the driver is **burst absorption at scale**: the ledger-feeding stream
absorbs ClickHouse stalls, and an in-RAM queue under the same stall is a memory
incident. That is a phase-5 sizing question, and `docs/roadmap.md` explicitly parks
Phase 5 as "backlog — size with traffic". If traffic is still small, the honest move
is to pick a `MAXLEN` you can defend and take the simplification now, while the
seam is still two modules wide.

Do **not** share the stream Redis with `Mora.Redix` (C1), and do not use lists (R2/R4).

## Appendix — verifying the assumptions above

```bash
rg -i "kafka|brod" lib config mix.exs          # the seam: producer.ex + consumer.ex
rg -n "config: \[:all\]|group_id|offset" lib/signal/consumer.ex   # R2, R4
rg -n "phash2|event_key" lib/signal/producer.ex                    # R3
rg -n "topic}:?#|:partition|:offset" lib/signal/consumer.ex        # R5
rg -n "raise" lib/auction/context.ex                              # the C1 argument
```
