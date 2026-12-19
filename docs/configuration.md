# Configuration

Both binaries read their configuration from the environment. Every variable can instead come from
a file: set `NAME_FILE=/path` (Docker and Kubernetes secrets) and the contents of the file are
used; `NAME` wins when both are set. In development, a `.env` file in the working directory fills
in what the environment lacks (copy [.env.example](../.env.example)); production never needs it.

## Secrets

| Variable | Used by | Notes |
|---|---|---|
| `DISCORD_TOKEN` | bot, worker | The bot token. Required |
| `RIOT_API_KEY` | bot, worker | The production key. Use `RIOT_API_KEY_FILE` to rotate it without a restart ([security.md](security.md#rotating-the-riot-api-key)) |
| `DATABASE_URL` | bot, worker | `postgres://user:pass@host:5432/db?sslmode=require` |
| `REDIS_URL` | bot, worker | `redis://[:pass@]host:6379/0`, or `rediss://` for TLS |

## Settings

| Variable | Default | Meaning |
|---|---|---|
| `LOG_LEVEL` | `info` | `debug`, `info`, `warn` or `error` |
| `HEALTH_ADDR` | `127.0.0.1:9100` (bot), `127.0.0.1:9101` (worker), `127.0.0.1:9102` (web) | Address of `/healthz`, `/readyz`, `/metrics` and `/health/shards`. Use `0.0.0.0:9100` in containers |
| `ATREUS_WEBSITE` | the repository | Shown by `/about` |
| `WEB_ADDR` | `127.0.0.1:8080` | Web: address the website listens on, without HTTPS. Use `0.0.0.0:8080` in containers, behind a proxy |
| `WEB_WORKERS` | `1` | Web: event loops, one thread each |
| `SITE_DIR` | `site` | Web: the directory of the website |
| `REDIS_POOL` | `8` (bot), `4` (worker) | Redis connections per process |
| `DATABASE_POOL` | `8` | PostgreSQL connections per process |
| `MIGRATE_ON_START` | `true` | Apply pending database migrations at start ([database.md](database.md#migrations)) |
| `SHARD_TOTAL` | unset | Total shards of the bot. Unset: this process runs every shard, with Discord's recommended count and automatic resharding |
| `SHARD_START` | `0` | First shard of this process |
| `SHARD_END` | `SHARD_TOTAL` | One past the last shard of this process |
| `REGISTER_COMMANDS` | `false` | Upload the slash commands at start (one process only; [#13](https://github.com/FabrizioCoder/Atreus/issues/13)) |
| `DISCORD_TEST_GUILD_ID` | unset | Development: register commands in this server only, where changes apply at once |
| `RIOT_RATE_LIMIT_SHORT` / `RIOT_RATE_LIMIT_LONG` | `500/10s`, `30000/10m` | Application limits of the Riot key, per region ([riot.md](riot.md#rate-limits)) |
| `RIOT_MAX_WAIT` | `10s` | Longest a Riot call waits for a rate limit slot |
| `STATIC_DIR` | `data/static` | Data Dragon store: data per patch, icons, splash art, emblems ([riot.md](riot.md#static-data)). Share it between bot and worker |
| `FEEDS_EVERY_SECONDS` | `120` | Worker: how often the `/alerts` posts are checked (Riot status, patch notes, free rotation) |
| `TRACKING_EVERY_SECONDS` | `15` | Worker: how often due tracked accounts are looked for ([tracking.md](tracking.md)) |
| `TRACKING_QUOTA` | `25` | Bot: accounts one server may follow with `/track` ([tracking.md](tracking.md#quotas-and-the-budget-guard)) |
| `TRACKING_BATCH` | `200` | Worker: tracked accounts claimed per round; a full batch starts the next round at once |
| `LANE_CHECK` | `false` | Bot and worker: offer `/lanecheck` and send its DMs; off until Riot approves it ([riot-policy.md](riot-policy.md)) |
| `LANE_CHECK_EVERY_SECONDS` | `60` | Worker: how often the users with Lane Check on are checked for a game that started ([stats.md](stats.md#lane-check)) |
| `LANE_CHECK_BATCH` | `100` | Worker: users checked per round |
| `STATS_CRAWL` | `false` | Worker: run the statistics crawler ([stats.md](stats.md)) |
| `STATS_PLATFORMS` | `la1` | Worker: platforms the crawler reads, comma separated (`la1,na1,euw1,kr`) |
| `STATS_MATCHES_PER_HOUR` | `600` | Worker: matches the crawler fetches an hour, per platform; it fetches less when tracking and commands use the budget |
| `STATS_PATCH_CAP` | `150000` | Worker: matches stored per patch; past it the crawler skips that patch's games |
| `STATS_TIMELINES` | `true` | Worker: fetch match timelines, for item paths, starting items and skill orders |
| `COOLDOWN_SCALE` | `1` | Bot: multiplies the uses of every per-user cooldown; `2` allows twice as many, `0.5` half ([security.md](security.md#threat-model)) |
| `GUILD_COMMANDS_PER_MINUTE` | `120` | Bot: commands one server may run per minute, all members together; `0` turns it off |
| `BLOCKED_USER_IDS` | (none) | Bot: Discord user IDs refused every command, comma separated |
| `BLOCKED_GUILD_IDS` | (none) | Bot: Discord server IDs refused every command, comma separated |

## Shard topology

A single process with no `SHARD_*` variables runs every shard. To scale out, run several `bot`
processes, each with a contiguous range: process *p* of *P* gets the range that
`edge.split(SHARD_TOTAL, P)[p]` returns (as even as possible, no overlap, no gap). For 16 shards
on 4 processes: `0–4`, `4–8`, `8–12`, `12–16` (`SHARD_END` is exclusive).

With ranges, resharding is not automatic: when `/health/shards` shows shards near 2,500 guilds
(Discord recommends one shard per 1,000), restart every process with a larger `SHARD_TOTAL`.

Each process reports its shards at `/health/shards`: state (`connecting`, `ready`,
`disconnected`), guilds, disconnects, last close code, seconds since the last event, and a
per-shard heartbeat round trip (`rtt_ms`, read from veyfert every minute). `/readyz` fails while any shard of
the process is not ready.

## Intents

Atreus asks Discord for the **`guilds`** intent only. It is not privileged.

| Intent | Requested | Why |
|---|---|---|
| `guilds` | yes | Guild joins and leaves (settings cleanup), channels (feed channels must exist and be writable) and roles (rank roles) |
| `guild_members` (privileged) | no | Rank-role sync reads and edits the members it needs through REST, one linked user at a time |
| `guild_presences` (privileged) | no | Live-game detection uses Riot's spectator API, not Discord presences |
| `message_content` (privileged) | no | There are no prefix commands |
| `guild_messages` | no | The bot never reads messages |

A feature that needs another intent must update this table and justify it in its pull request.

## Permissions

What Atreus needs in a server, beyond answering commands:

| Permission | Why |
|---|---|
| View Channel, Send Messages, Attach Files | Posting the cards of `/alerts`, `/track` and the weekly leaderboard in their channels |
| Manage Roles | Only for rank roles (`/rankroles`): creating one role per tier and giving members theirs. Atreus's own role must sit above the rank roles, which it creates at the bottom |

The public invite is https://discord.com/oauth2/authorize?client_id=1580246138764792052. It names no
permissions: Discord takes them from the application's default install settings, which must ask for
exactly the ones above.

| Installed on | Scopes | Permissions |
|---|---|---|
| A server | `bot`, `applications.commands` | `268471296` |
| A personal account | `applications.commands` | none |
