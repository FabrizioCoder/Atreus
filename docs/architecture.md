# Architecture

Atreus is two binaries that share one V module tree:

- **`bot`** runs the Discord gateway shards and answers slash commands, components and modals.
- **`worker`** runs everything that is not a reply to a user: tracking, the match crawler, the
  Data Dragon sync, scheduled posts and the job queue.

Both talk to PostgreSQL (durable data, job queue) and Redis (cache, rate limits, gateway sessions),
and both call Riot only through the shared client in `riot/`. See
[ADR-001](adr/0001-gateway-with-sharding.md) for the Discord connection and
[ADR-002](adr/0002-postgresql-and-redis.md) for storage.

```
                 Discord gateway (wss)             Riot API (https)
                        │                                ▲
           ┌────────────▼─────────────┐                  │
           │ bot (N processes)        │      ┌───────────┴───────────┐
           │  shards → commands       ├─────►│ riot: limiter, cache, │
           └────────────┬─────────────┘      │ coalescing, breaker   │
                        │                    └───────────▲───────────┘
           ┌────────────▼─────────────┐                  │
           │ PostgreSQL   Redis       │◄─────────────────┤
           └────────────▲─────────────┘                  │
           ┌────────────┴─────────────┐                  │
           │ worker (M processes)     ├──────────────────┘
           │  jobs, tracking, stats   │──► Discord REST (alerts, posts)
           └──────────────────────────┘
```

## Layout

| Path | Layer | What lives there |
|---|---|---|
| `config/` | 0 | Configuration from the environment and secret files; the `Secret` type that never prints |
| `obs/` | 1 | Structured JSON logs, request ids, metrics, health |
| `i18n/` | 2 | Message catalogs (es, en), locale resolution, plurals and number formatting |
| `store/` | 2 | Storage interfaces, their PostgreSQL and Redis implementations, migrations and fakes |
| `riot/` | 3 | Riot API client: routing, models, errors, rate limiter with priority classes, cache, retries, breaker |
| `staticdata/` | 3 | Data Dragon and CommunityDragon sync and the local asset store |
| `jobs/` | 3 | PostgreSQL job queue: claiming, retries, dead letters |
| `input/` | 4 | Validation and normalization of user input (Riot IDs, regions, numbers), mention safety |
| `render/` | 4 | Image cards: SVG templates, the rasterizer and the render cache |
| `tracking/` | 5 | Tracked-account registry, polling, LP snapshots and the events they produce ([tracking.md](tracking.md)) |
| `stats/` | 5 | Numbers from matches: player stats, the statistics rows of a crawled match, tiers and builds from the aggregates |
| `commands/` | 6 | Slash commands, components and their responses |
| `crawl/` | 6 | The statistics crawler: ladder seeds, match ingestion, the hourly aggregates and patch retention ([stats.md](stats.md)) |
| `edge/` | 6 | Discord-edge infrastructure: shard topology and health, gateway sessions, command registration, the Discord cache adapter |
| `web/` | 6 | The website: routes, headers and, later, pages made from data; the only module that uses viltrum |
| `cmd/bot`, `cmd/worker`, `cmd/web` | 7 | Entry points: wiring, flags, lifecycle |
| `tools/` | 7 | Developer and CI tools; not part of the binaries |

## Import rules

A module may import only modules from **a lower layer**. Two more rules:

- `veyfert` is imported only by `commands/`, `edge/`, `cmd/` and `tools/`: everything below them is
  independent of Discord and can be tested without it.
- Nothing imports `cmd/` or `tools/`.

`tools/check_layers.vsh` enforces these rules and runs in CI. When a new module is added, add it
to the table above and to the `layers` map in that script.

Why: the Riot client, storage and i18n are shared by both binaries; keeping them below the
Discord edge prevents circular imports, keeps them testable with fakes, and makes it obvious
where a feature belongs.

## Requests and data flow

1. A slash command arrives on a shard. `commands/` validates the input (`input/`), defers when it
   will call Riot ([#10](https://github.com/FabrizioCoder/Atreus/issues/10)) and calls the Riot client.
2. The Riot client acquires a slot from the distributed rate limiter, answers from the cache or
   coalesces with an identical in-flight request, and retries or trips the per-region breaker on
   failures.
3. The command renders an image card (`render/`) from Data Dragon assets stored locally
   (`staticdata/`) and the localized strings (`i18n/`), and edits the deferred reply.

Background work (tracking polls, alerts, recaps, the crawler) runs in the worker as jobs in the
PostgreSQL queue, under a per-region request budget so it never starves interactive commands.

### The job queue

The queue is `store.Jobs` on the `jobs` table, worked by `jobs.Runner`
([#59](https://github.com/FabrizioCoder/Atreus/issues/59)).

- **Claiming:** a worker claims a due job with `FOR UPDATE SKIP LOCKED`, so two workers never
  take the same row. The claim is a lease (2 minutes by default) that a heartbeat renews at a
  third of its length while the handler runs.
- **A worker that dies** stops renewing. When the lease runs out, another worker claims the
  job again. Completing checks `locked_by`, so a worker that comes back late cannot finish a job
  someone else now holds.
- **Delivery is at least once.** Every handler makes its effect idempotent with a unique key:
  a row inserted with `ON CONFLICT DO NOTHING`, or a claim like `feed_posts`. A job that runs
  twice has its effect once. `jobs/runner_test.v` kills a worker before and after the effect
  and checks both.
- **Failures** retry with backoff (30 s, doubling up to an hour). After `max_attempts` (5) the
  job is a dead letter: finished with its last error, listed by `Jobs.dead`, and removed by
  retention after `retention_jobs_days`. A worker that dies on the last attempt also leaves a
  dead letter (`lease expired`).
- **Idempotency keys** (`idempotency_key`, unique) stop the same job from being added twice,
  such as one poll per account and minute.
- **On shutdown** the worker stops claiming and lets the job in progress finish (up to 30 s).

Channel feeds set with `/alerts` (Riot status, patch notes, the free rotation) are posted by the
worker's `commands.FeedPoster` every `FEEDS_EVERY_SECONDS`, over Discord's REST API with the
same cards the bot draws. Each item is claimed in `feed_posts` before it is sent, so it goes
out once per channel even with several workers; a failed send gives the claim back. Status
posts are edited when Riot updates the incident and once more when it is resolved.
