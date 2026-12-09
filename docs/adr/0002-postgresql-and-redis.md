# ADR-0002: PostgreSQL and Redis, and the storage interfaces

## Status
Accepted (2026-12-09).

## Context
Atreus keeps two kinds of state:

- **Durable data** that must survive anything: users and their linked Riot accounts, guild
  settings, tracked accounts and subscriptions, LP snapshots, match history for statistics and
  the background job queue. It is relational (users ↔ accounts ↔ guilds ↔ subscriptions) and
  needs transactions and constraints.
- **Shared ephemeral state** that every process must see at once and that may be lost without
  harm: the Riot response cache, the distributed rate limiter, request coalescing, gateway
  sessions and the Discord cache.

Several `bot` and `worker` processes run at the same time, so in-memory state per process is
not enough for either kind. V's standard library ships `db.pg` (libpq) and `db.redis`, both
usable from the pinned toolchain.

## Decision
- **PostgreSQL** (16 or later) holds every piece of durable data and the job queue
  (`SELECT … FOR UPDATE SKIP LOCKED`). Access goes through a pool, prepared statements only and
  versioned migrations ([#24](https://github.com/FabrizioCoder/Atreus/issues/24)).
- **Redis** (7 or later, or a compatible server) holds the shared ephemeral state. Every key has
  a TTL or a bounded size. Losing Redis costs performance (more Riot calls, re-identifying
  shards), never correctness.
- Feature code never sees a driver: it uses the interfaces below, and tests use in-memory fakes
  of the same interfaces.

### Interfaces

| Interface | Store | Operations | Consistency expectation |
|---|---|---|---|
| `Accounts` | PostgreSQL | users, linked Riot accounts, link challenges | Strong. A Riot account (PUUID) links to one Discord user; enforced by a unique constraint |
| `Guilds` | PostgreSQL | guild settings: locale, default region, feed channels | Strong. Readers may cache for 60 s; writes invalidate the Redis copy |
| `Tracking` | PostgreSQL | tracked-account registry, subscriptions, LP snapshots, last seen match | Strong for the registry and subscriptions; snapshots are append-only and idempotent by (account, queue, time) |
| `Matches` | PostgreSQL | stored matches, participants and aggregates for statistics | Append-only, idempotent by match id. Aggregates are eventually consistent (recomputed by jobs) |
| `Jobs` | PostgreSQL | enqueue with idempotency key, claim with lease, complete, fail with retry | At-least-once delivery; handlers must be idempotent. An idempotency key enqueues once |
| `Kv` | Redis | get, set with TTL, delete, set-if-absent | Best effort, last write wins. Values may vanish at any time |
| `RateLimiter` | Redis | atomically take a slot in every window of a key, or say how long to wait | Atomic per key (one Lua script). Never over-admits; may under-admit after a Redis failover |
| `Sessions` | Redis | gateway session id, sequence and resume URL per shard | Best effort. A missing or stale session falls back to a new identify |
| Discord cache adapter | Redis | veyfert's typed cache for the few types features need | Eventually consistent, fed by gateway events of every process |

## Alternatives considered
- **SQLite per process**: no sharing between processes or machines.
- **PostgreSQL only** (cache and rate limiter in tables): the limiter needs thousands of atomic
  increments per second with expiry, which Redis does natively; unlogged tables would still
  add load to the database that holds durable data.
- **Redis only**: no relational integrity, and durability depends on persistence settings.
- **A separate queue (RabbitMQ, NATS)**: one more service to run and back up; PostgreSQL's
  `SKIP LOCKED` covers the expected volume and keeps jobs transactional with the data they touch.

## Consequences
- Two services to operate, back up (PostgreSQL only) and monitor.
- Code depends on interfaces, so unit tests run without either service; integration tests use
  the real ones in CI (service containers) and in `docker compose`.
- Revisit if the job queue exceeds what one PostgreSQL primary sustains, or if Redis memory
  for the cache grows beyond one node: then shard the cache by region or move the queue out.
