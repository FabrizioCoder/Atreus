# Shared Discord cache

Every bot process reads and writes one cache in Redis, through `edge.RedisCacheAdapter`, an
adapter for veyfert's typed cache (#14). A shard that receives a `GUILD_CREATE` stores the guild,
and any other process, a worker included, reads the same value. The test
`edge/cache_test.v` runs veyfert's adapter conformance suite and two clients that share one
Redis.

## What is cached

Only what features need (`edge.cache_options`):

| Resource | Why | Key |
|---|---|---|
| Guilds | Locale and name for guild settings, leaderboards | `atreus:dc:guild:<guild>` |
| Channels | Checking feed channels exist and the bot can post | `atreus:dc:channel:<channel>` |
| Roles | Rank roles | `atreus:dc:role:<guild>:<role>` |

Members, users, messages, presences, voice states, emojis and stickers are not cached: Atreus
only asks for the `guilds` intent (see [configuration.md](configuration.md#intents)). Values are
JSON with a 7 day TTL, renewed on every write, so the cache of a guild the bot left empties on
its own.

Gateway state lives next to it: resume sessions at `atreus:gw:session:<total>:<shard>` (5 min
TTL) and the command upload stamp at `atreus:commands:stamp:<scope>`.

## Memory per type

Measured with `tools/cache_memory.sh` against the development test guild on Redis 7
(`MEMORY USAGE`, which includes Redis' per-key overhead):

| Type | Redis per key | JSON per key |
|---|---|---|
| Guild | 592 B | 494 B |
| Channel | 338 B | 231 B |
| Role | 274 B | 150 B |
| Resume session (one per shard) | 192 B | — |
| Command stamp (one per scope) | 608 B | 476 B |

The test guild is small, so these are lower bounds per object: channels with many permission
overwrites and guilds with many features are larger.

### Estimate

A typical community server has around 30 channels and 20 roles:
592 + 30 × 338 + 20 × 274 ≈ 16 KB per guild.

| Guilds | Cache |
|---|---|
| 1,000 | ~16 MB |
| 10,000 | ~160 MB |
| 100,000 | ~1.6 GB |

Discord allows 500 channels and 250 roles per guild, so a few very large servers can weigh
~250 KB each. If memory becomes a problem, the next steps are, in order: cache only text
channels, store a trimmed struct instead of Discord's full object, and drop roles for guilds
without rank roles enabled.

## Reproducing

```sh
make build && ./bin/bot                      # with REDIS_URL set; let it join its guilds
tools/cache_memory.sh "$REDIS_URL"           # or REDIS_CLI="docker exec -i <redis> redis-cli"
```
