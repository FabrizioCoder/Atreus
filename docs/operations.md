# Operations

How Atreus runs: the development stack, the production layout, health and shutdown, what to
watch, and how to back up, restore and roll back. Performance targets are in
[performance.md](performance.md); secrets and the threat model in [security.md](security.md).

## Development stack

[`compose.yaml`](../compose.yaml) runs PostgreSQL, Redis, the bot, the worker and the website, built from the
[Dockerfile](../Dockerfile):

```sh
cp .env.example .env              # DISCORD_TOKEN, RIOT_API_KEY, DISCORD_TEST_GUILD_ID
docker compose up --build         # the whole stack; Ctrl-C stops it gracefully
docker compose up -d postgres redis   # only the databases, for `v run cmd/bot` on the host
docker compose --profile observability up -d   # adds Prometheus and Grafana (below)
```

The compose file sets `DATABASE_URL`, `REDIS_URL` and `HEALTH_ADDR` for the containers, so the
same `.env` works on the host (127.0.0.1) and in the stack. PostgreSQL (5432), Redis (6379),
the website (8080), Prometheus (9090) and Grafana (3000) listen on 127.0.0.1 only.

## Production

[`deploy/compose.production.yaml`](../deploy/compose.production.yaml) is the layout the
production host runs:

- The same image runs the bot (`/app/bot`), the worker (`/app/worker`) and the website (`/app/web`).
  `ATREUS_TAG` picks the release.
- PostgreSQL and Redis sit on an internal network that only these containers reach. No port is
  published: the bot and the worker only call out, to Discord and Riot.
- Secrets live in `atreus.env` and `postgres.env` next to the compose file, with mode 600. They
  never go in the repository or in the image ([security.md](security.md)).
- Every name starts with `atreus-`: the project, the containers, the volumes and the networks.
  This keeps Atreus apart from anything else on a shared host.
- Logs rotate (json-file, 3 × 10 MB per container).
- The bot and the worker may use 1 GB of memory each. Docker restarts the one that passes it, so a
  leak cannot take the host's memory.

A release is a new image tag: build it, set `ATREUS_TAG`, then run `docker compose up -d bot worker web`.
Migrations apply at start ([database.md](database.md)). To roll back, set the previous tag and run
the same command. If the release added a migration, roll the schema back first (below).

## Health and shutdown

Each process serves a few pages on `HEALTH_ADDR` (bot 9100, worker 9101, web 9102):

| Path | Answer |
|---|---|
| `/healthz` | 200 while the process is alive |
| `/readyz` | 200 when every readiness check passes: database, Redis and, for the bot, a ready shard |
| `/metrics` | Prometheus text format (below) |
| `/health/shards` | The bot only: JSON with each shard's state, latency and guild count |

On SIGTERM or SIGINT:

- **The bot** closes the gateway, so no new interaction arrives. It then waits up to 25 seconds
  for the deferred commands still working to send their answer (`InFlight.drain`), saves the
  gateway sessions so the next start resumes them, and exits.
- **The website** stops accepting connections and closes the open ones within a second.
- **The worker** stops claiming jobs and lets the running job finish (up to 30 seconds; after
  that its lease runs out and another worker takes it). It then stops tracking, the crawler,
  Lane Check, feeds and retention.

Both compose files give the containers `stop_grace_period: 45s`, so Docker does not kill them
before this finishes.

## The website

The public copy is on Vercel's free plan, at https://atreus-bot.vercel.app. It is the same files with
the same headers ([`deploy/vercel.json`](../deploy/vercel.json)):

```sh
tools/publish_site.sh          # a build without the public address, to check it first
tools/publish_site.sh --live   # publishes; only for a commit that is on main
```

- It needs `VERCEL_TOKEN`, from the environment or `.env`. Nothing publishes by itself: the token is
  not in GitHub, where anyone who can push could use it.
- The free plan is for personal or non-commercial use. Ads, payments or donations need another look
  at [Vercel's terms](https://vercel.com/legal/terms).
- Pages made from the bot's data (#71) cannot go there: the database is only reachable on the host.

`web` is the other way to serve it, on the host itself. It serves [`site/`](../site/README.md) with [viltrum](https://github.com/Tuntii/viltrum), the web
framework in V's standard library. It runs apart from the bot because a panic in V ends the
process: a fault in the website cannot stop the bot.

- It gets no secrets, and in production its network reaches neither the databases nor the internet.
- It speaks plain HTTP. To publish it, an HTTPS proxy on the host joins the `atreus-web` network and
  sends a domain to `http://atreus-web:8080`. The proxy adds `Strict-Transport-Security`. Then set
  `ATREUS_WEBSITE` to the address, so `/about` links it.
- Only a count of answers by status is kept (`web_requests_total`). There is no access log; the
  proxy may have its own.

## Observability

**Logs** are one JSON object per line on stdout:

- Every line has `level`, `msg`, `service` and `ts`.
- Command lines also carry `rid`, the request id. A user sees the same id in a generic error
  message ("reference …"), so a support question leads straight to its log lines.
- Secrets are redacted before anything is written ([security.md](security.md)).
- `LOG_LEVEL=debug` adds one `riot call` line per Riot request, with the region, method, client
  class, status and milliseconds.

**Metrics** on `/metrics`, the ones a dashboard needs:

| Metric | What it shows |
|---|---|
| `shard_up{shard}`, `shard_disconnects_total`, `gateway_heartbeat_latency_seconds` | Gateway health |
| `commands_total{command,outcome}`, `command_seconds{command}` | Command volume, failures and time to the final answer |
| `riot_requests_total{region,method,status}`, `riot_request_seconds{method}` | Riot calls, rate-limit hits (`status="429"`) and latency |
| `riot_budget_used_ratio{routing}` | How full the fullest application rate window is, 0–1 (worker) |
| `riot_breaker_rejections_total`, `riot_cache_total{result}` | Calls refused by the circuit breaker, cache hit rate |
| `jobs_pending{kind}`, `jobs_total`, `job_seconds` | Job queue depth, results and duration |
| `tracking_accounts`, `tracking_polls_total`, `tracking_stretch{routing}` | Tracking load and how much the budget guard slowed it |
| `render_seconds`, `render_cache_total` | Card rendering |
| `crawl_*` | The statistics crawler ([stats.md](stats.md)) |

**Dashboard.** `docker compose --profile observability up -d` starts Prometheus, which scrapes
both processes, and Grafana at <http://127.0.0.1:3000>. Grafana opens with the **Atreus
overview** dashboard ([`deploy/grafana/dashboards/atreus-overview.json`](../deploy/grafana/dashboards/atreus-overview.json)):

- shards ready, heartbeat, disconnects and commands per minute
- command latency p50/p95/p99 and outcomes
- Riot budget use per routing value, requests by status, 429s and breaker rejections, Riot p95 per method
- job queue depth and the tracking stretch

In production, point any Prometheus at the two health addresses. The dashboard JSON imports as is.

## Alerts

[`tools/watchdog.sh`](../tools/watchdog.sh) runs on the host every minute and posts to a Discord
webhook when something breaks, once, and again when it is over:

| Alert | After |
|---|---|
| A container is stopped, missing or unhealthy; the bot or the worker does not answer, or its `/readyz` fails (a shard, PostgreSQL or Redis) | 3 minutes in a row, so a deploy or a reconnecting shard is silent |
| Docker had to restart a container | at once, at most one message an hour per container |
| Riot refuses the API key (401 or 403 in `riot_requests_total`) | 3 minutes in a row |
| Less than 20 GB free on the disk of the backups | 2 minutes |
| No database backup in 26 hours | at once |

It runs outside the containers, so it also speaks when the bot cannot. It needs `docker`, `curl`,
`jq` and `flock` on the host, opens no port and reads only the `atreus-*` containers. It cannot
report that the whole host is down, or that the host has no internet.

Set it up once:

1. In Discord: the channel's settings, Integrations, Webhooks, New Webhook, Copy Webhook URL.
2. On the host, put that URL alone in `~/atreus/watchdog.webhook`, mode 600. It is a secret:
   whoever has it can post in the channel. If it leaks, delete the webhook in Discord and make
   another.
3. `tools/watchdog.sh --test` posts a test message.
4. Add it to cron:

```sh
# * * * * * cd $HOME/atreus && tools/watchdog.sh >>$HOME/watchdog/watchdog.log 2>&1
```

`MIN_FREE_GB`, `MAX_BACKUP_HOURS`, `PATIENCE` (minutes), `SERVICES`, `BACKUP_DIR`, `STATE_DIR` and
`WEBHOOK_FILE` change the defaults. Before stopping the stack on purpose, comment out the cron line.

With a Prometheus, these are worth adding (thresholds come from [performance.md](performance.md)):

- command p95 over 3 s for 10 minutes
- `riot_budget_used_ratio > 0.9` for 10 minutes
- `jobs_pending` growing for 30 minutes

## Backups

[`tools/backup.sh`](../tools/backup.sh) runs on the host. It takes a compressed `pg_dump` inside
the PostgreSQL container, checks that `pg_restore --list` can read it, stores it with mode 600,
and keeps the newest `KEEP` (14 by default):

```sh
BACKUP_DIR=/home/atreus/backups KEEP=14 tools/backup.sh
# cron, every day at 04:10 UTC:
# 10 4 * * * cd $HOME/atreus && BACKUP_DIR=$HOME/backups KEEP=14 tools/backup.sh >>$HOME/backups/backup.log 2>&1
```

Redis holds only caches and short-lived state, so it is not backed up. A dump on the same disk
does not survive losing the host: copy `BACKUP_DIR` off the host as well (rsync, or object
storage).

What a dump contains: linked accounts and settings, tracking, snapshots and stored matches, and
the statistics tables ([privacy.md](privacy.md)). Treat it with the same care as the database.
When a user deletes their data from `/privacy`, the live database forgets them at once; their rows leave the
backups as old dumps rotate out, within `KEEP` days.

## Restore drill

[`tools/restore_drill.sh`](../tools/restore_drill.sh) restores a dump into a scratch database
next to the live one (`atreus_restore_drill`), then compares:

- the schema version with the live database;
- each table's row count, restored next to live.

It drops the scratch database at the end and never touches the live one. The `Nightly`
workflow runs a backup and the drill against a database with the current schema.

**Last drill on production** (2026-12-14, schema version 9): the dump was 102 MB, 19 hours old. It
restored in 57 s into 1.5 GB, and the whole drill took 65 s. The tables that do not grow matched the
live ones; the statistics tables were behind by what the crawler had stored since. Production
takes a backup every day at 04:10 UTC and keeps 14 days. Run the drill after setting
up backups, and then once a month:

```sh
BACKUP_DIR=/home/atreus/backups tools/restore_drill.sh          # the newest dump
tools/restore_drill.sh /home/atreus/backups/atreus-20261210T041000Z.dump
```

**A real restore** (the database is lost or corrupted):

1. Stop the writers: `docker compose stop bot worker`.
2. Recreate the database:
   `docker exec atreus-postgres psql -U atreus -d postgres -c 'DROP DATABASE atreus' -c 'CREATE DATABASE atreus'`
3. Restore the dump:
   `docker exec -i atreus-postgres pg_restore -U atreus -d atreus --no-owner --exit-on-error < DUMP`
4. Start a release whose schema version is the dump's or newer. A newer release migrates the
   restored database forward at start: `docker compose up -d bot worker`.
5. Check `/readyz` on both processes and the dashboard.

## Migration rollback

Every migration has a `down` that CI applies and re-applies ([database.md](database.md)). The
image ships the `migrate` tool next to the binaries:

```sh
docker compose run --rm --no-deps worker /app/migrate status
docker compose stop bot worker
docker compose run --rm --no-deps worker /app/migrate down 1   # with the NEW release's image
# set ATREUS_TAG to the previous release, then:
docker compose up -d bot worker
```

Roll back with the image of the release that added the migration: an older binary does not know
its `down` step. Some `down` steps drop what the migration added, for example the statistics
tables (0007) or the Lane Check columns (0008). If that data matters, take a backup first.
