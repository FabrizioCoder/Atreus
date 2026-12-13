# Atreus

A League of Legends Discord bot written in [V](https://vlang.io) on top of [veyfert](https://github.com/MARCROCK22/veyfert).

Status: **early development**. The roadmap lives in the [issues](../../issues) and [milestones](../../milestones); the [documentation](docs/README.md) starts with the [architecture overview](docs/architecture.md).

## Goals

- **Scalable:** sharded gateway, stateless-where-possible processes, shared state in Redis and PostgreSQL.
- **Efficient with Riot's API:** one rate limiter, one cache and one request coalescer for every call; each tracked account is polled once no matter how many servers follow it.
- **Secure and robust:** validated input, no secrets in the repo, graceful degradation when Riot or Discord misbehave.
- **Bilingual:** English and Spanish from day one, with room for more locales.

## Planned architecture

| Piece | Choice |
|---|---|
| Discord connection | Gateway with sharding (veyfert). A stateless HTTP-interactions mode is a documented fallback |
| Binaries | `bot` (shards and commands), `worker` (tracking, crawler, jobs) and `web` (the website, on viltrum) |
| Storage | PostgreSQL for durable data, Redis for cache, rate limits and gateway sessions |
| Riot API | One client with a distributed per-region rate limiter, TTL cache and request coalescing |

## Roadmap

Milestones: M0 Foundations, M1 Discord edge, M2 Riot client, M3 Accounts, M4 Lookup commands, M5 Tracking & community, M6 Stats pipeline, M7 Scale & operations, M8 Ideas.

Issues are labelled by `type:*`, priority (`P0` to `P3`) and `area:*`.

## Getting started

```sh
tools/bootstrap.sh          # the pinned V and veyfert (docs/toolchain.md)
cp .env.example .env        # fill in DISCORD_TOKEN and RIOT_API_KEY
make build && bin/bot
```

Or everything in containers, PostgreSQL and Redis included:
`docker compose up --build` ([docs/operations.md](docs/operations.md)).

## Configuration

Secrets are read from the environment or from secret files (`NAME_FILE`); see [docs/configuration.md](docs/configuration.md). Copy `.env.example` to `.env` (ignored by git) for development. Never commit keys or tokens: CI scans every push for them ([docs/security.md](docs/security.md)).

## Legal

Atreus isn't endorsed by Riot Games and doesn't reflect the views or opinions of Riot Games or anyone officially involved in producing or managing Riot Games properties. Riot Games and all associated properties are trademarks or registered trademarks of Riot Games, Inc.

## License

MIT. See [LICENSE](LICENSE).
