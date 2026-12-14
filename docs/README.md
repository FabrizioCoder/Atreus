# Atreus documentation

Start with the [architecture overview](architecture.md); every other page links back to it.

| Document | What it covers |
|---|---|
| [architecture.md](architecture.md) | The two binaries, module layout, layers and import rules, request flow |
| [configuration.md](configuration.md) | Every environment variable, secret files, shard topology and gateway intents |
| [commands.md](commands.md) | Answering, deferring, failing, cooldowns and translated text in commands |
| [rendering.md](rendering.md) | The image card kit: frame, text fitting, page controls, render cache and render times |
| [database.md](database.md) | PostgreSQL access, the no-string-SQL rule, migrations and their tool, database tests |
| [privacy.md](privacy.md) | What Atreus stores, for how long, and what deleting a user removes |
| [riot.md](riot.md) | The Riot client: routing, errors, cache times, rate limits, breaker, key rotation, static data, fake server |
| [tracking.md](tracking.md) | Tracked accounts: the registry, polling tiers, match deduplication, fan-out and the call budget per 1000 accounts |
| [stats.md](stats.md) | Our own statistics: the crawler, the stored rows, aggregates, minimum samples and the stats commands |
| [cache.md](cache.md) | The shared Discord cache in Redis, what it holds and its memory per type |
| [toolchain.md](toolchain.md) | The pinned V and veyfert versions, setting up a machine, the upgrade procedure |
| [security.md](security.md) | Secrets handling, log redaction, key rotation, leaked-secret response, threat model, dependency review |
| [operations.md](operations.md) | Development stack, production layout, health and shutdown, metrics and dashboard, alerts, backups, restore drill, migration rollback |
| [performance.md](performance.md) | SLOs, the load test and its latest numbers, capacity notes |
| [riot-policy.md](riot-policy.md) | Riot's policies against every feature, with a decision for each (draft for the owner) |
| [launch.md](launch.md) | The Riot registration update and the checklist before the public invite |
| [design-notes.md](design-notes.md) | M8 ideas: what each would change, its data, its policy outcome and open questions |
| [style.md](style.md) | How to write docs, code comments and user-facing text |
| [adr/](adr/README.md) | Architecture decision records |
| [adr/0001-gateway-with-sharding.md](adr/0001-gateway-with-sharding.md) | ADR-001: the sharded gateway and the HTTP fallback trigger |
| [adr/0002-postgresql-and-redis.md](adr/0002-postgresql-and-redis.md) | ADR-002: PostgreSQL, Redis and the storage interfaces |
| [adr/0003-card-renderer.md](adr/0003-card-renderer.md) | ADR-003: resvg linked into the binaries renders the image cards |
| [adr/0004-own-statistics.md](adr/0004-own-statistics.md) | ADR-004: Atreus crawls ranked games for its own statistics |
| [spikes/0001-wss-tls-stability.md](spikes/0001-wss-tls-stability.md) | The wss/TLS soak (13 hours, three shard setups) and the mitigation it chose |
| [spikes/0002-stats-pipeline.md](spikes/0002-stats-pipeline.md) | API budget, sample sizes and storage for our own statistics |

Outside `docs/`: [README](../README.md), [CONTRIBUTING](../CONTRIBUTING.md),
[SECURITY](../SECURITY.md) and the [issue and PR templates](../.github/).

`tools/check_docs.vsh` fails CI when a Markdown file under `docs/` is not linked from this index.
