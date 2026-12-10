# Atreus documentation

Start with the [architecture overview](architecture.md); every other page links back to it.

| Document | What it covers |
|---|---|
| [architecture.md](architecture.md) | The two binaries, module layout, layers and import rules, request flow |
| [configuration.md](configuration.md) | Every environment variable, secret files, shard topology and gateway intents |
| [toolchain.md](toolchain.md) | The pinned V and veyfert versions, setting up a machine, the upgrade procedure |
| [security.md](security.md) | Secrets handling, log redaction, key rotation, leaked-secret response |
| [style.md](style.md) | How to write docs, code comments and user-facing text |
| [adr/](adr/README.md) | Architecture decision records |
| [adr/0001-gateway-with-sharding.md](adr/0001-gateway-with-sharding.md) | ADR-001: the sharded gateway and the HTTP fallback trigger |
| [adr/0002-postgresql-and-redis.md](adr/0002-postgresql-and-redis.md) | ADR-002: PostgreSQL, Redis and the storage interfaces |
| [spikes/0001-wss-tls-stability.md](spikes/0001-wss-tls-stability.md) | The wss/TLS soak (13 hours, three shard setups) and the mitigation it chose |

Outside `docs/`: [README](../README.md), [CONTRIBUTING](../CONTRIBUTING.md),
[SECURITY](../SECURITY.md) and the [issue and PR templates](../.github/).

`tools/check_docs.vsh` fails CI when a Markdown file under `docs/` is not linked from this index.
