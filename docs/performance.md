# Performance

Service level objectives (SLOs), how they are measured, and the latest measurements. Where to
watch them in production is in [operations.md](operations.md).

## SLOs

| What | Objective | Why | Measured by |
|---|---|---|---|
| Interaction acknowledged (deferral or reply) | p99 ≤ 1 s | Discord drops an interaction not answered within 3 s | `make load-test`, ack |
| Command answered, Riot data cached | p95 ≤ 1.5 s | Most lookups repeat within the cache lifetime | `make load-test`, cached phase |
| Command answered, Riot data not cached | p95 ≤ 3 s, with Riot answering in 120 ms | Several Riot calls in a row, then a card | `make load-test`, uncached phase; `command_seconds` |
| Card render | p95 ≤ 300 ms on an idle core | One render per page every 15 minutes | `make bench-render` ([rendering.md](rendering.md)) |
| Commands never starved by background work | Interactive calls keep 30% of every rate window | Tracking and the crawler queue behind users | `riot/limiter_test.v` ([riot.md](riot.md)) |
| Shards ready | 99.5% of each month | The bot is down for a guild while its shard is | `shard_up` |
| Commands that fail on our side | ≤ 1% of `commands_total` over a day, outside Riot outages | Riot outages have their own message and do not count | `commands_total{outcome}` |

A missed SLO blocks a release only for the first four rows, which the tools measure before a
release. The last two are watched in production ([operations.md](operations.md#observability)).

## Load test

[`tools/load_test`](../tools/load_test/main.v) sends `/profile` through the real command path:

- the interaction handler, the deferral and the cooldown;
- the Riot client with its limiter and cache;
- the renderer, and the edit that answers.

Two things are stand-ins, so the numbers measure Atreus itself: Riot is the fake server with a
fixed delay, and Discord is the testing transport. The test runs two phases:

- **cached**: one request fills the response cache, then every request is served from it;
- **uncached**: the client stores nothing, so every request makes its Riot calls again.

```sh
make load-test                         # 200 requests per phase, 8 at a time, Riot at 120 ms
v -prod run tools/load_test 500 16 250 # requests, concurrency, Riot delay in ms
```

It prints throughput and latency percentiles, then checks the first three SLOs. A miss exits
with status 1.

**Latest run** (2026-12-10, 4 cores, a developer laptop, 200 requests per phase, 8 concurrent, Riot at 120 ms):

| Phase | Throughput | Ack p99 | Answer p50 | Answer p95 | Answer p99 |
|---|---|---|---|---|---|
| cached | 63 /s | 22 ms | 119 ms | 170 ms | 212 ms |
| uncached | 9.4 /s | 16 ms | 835 ms | 884 ms | 1345 ms |

The uncached time is mostly Riot calls:

- Six calls in a row: account, summoner, league, mastery, match ids and live game.
- Then the matches, read five at a time (`riot.Client.matches_by_id`). The fixtures hold two
  matches; a real `/profile` reads twenty, which is four more rounds, about 1.3 s in all at
  120 ms per call.
- Before the matches were read side by side, the same run measured p95 1011 ms and p99 3249 ms.

The p99 also includes waits for a rate-limit slot: the test's limiter allows 500 requests per
10 s, and the phase asks for more than that. That is the intended behaviour under load:
commands wait for a slot (up to `RIOT_MAX_WAIT`) instead of failing.

**Nightly.** The `Nightly` workflow ([`.github/workflows/nightly.yml`](../.github/workflows/nightly.yml))
runs `make load-test` and `make bench-render` every night and keeps their output as an
artifact. A missed SLO fails the run.

## Capacity notes

- A process renders cards on the thread of each command. Cards are about 100 ms of CPU, so one
  core serves roughly 10 uncached cards per second. Cached pages cost a Redis read.
- The Riot key is the real ceiling. A production key's 500 requests per 10 s per region, at
  about 26 calls per uncached `/profile` (six, then twenty matches), is about 2 uncached
  profiles per second per region. Matches are cached for a long time, so a player seen before
  costs the six calls. Commands may use up to 100% of each window, tracking 70% and the crawler 40%, and
  the reserves keep commands first.
- Tracking costs are in [tracking.md](tracking.md); the crawler's are in [stats.md](stats.md)
  and [spike 0002](spikes/0002-stats-pipeline.md).
