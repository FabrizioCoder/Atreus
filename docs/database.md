# Database

PostgreSQL holds what must not be lost: users and their linked Riot accounts, link challenges,
guild settings, tracked accounts, subscriptions, channel feeds, LP snapshots, matches and the job
queue
([ADR-002](adr/0002-postgresql-and-redis.md)). Redis only caches.

## Access

Every statement goes through `store.Pg` (`store/pg.v`), a pool of `DATABASE_POOL` connections
over libpq. Values always travel apart from the SQL text (`PQexecParams`, `$1`, `$2`…), so a
query is never built from input ([#24](https://github.com/FabrizioCoder/Atreus/issues/24)).
`tools/check_sql.vsh` (part of `make check`) fails CI when:

- a module other than `store` imports `db.pg`;
- the SQL passed to `query`, `exec` or `script` is not a plain literal: interpolation (`${}`),
  `+`, or a variable that is not one of the known constants (the embedded migrations).

Transactions (`Pg.tx`) run at READ COMMITTED. V's driver defaults to REPEATABLE READ, whose
snapshot would hide rows committed while a transaction waits on a lock.

NULL reads as `''` (`store.col`); write NULL with `NULLIF($n, '')`.

## Migrations

Migrations live in `store/migrations/NNNN_name.up.sql` and `.down.sql` and are embedded in the
binaries (`store.migrations`), so a binary always carries the schema it expects. The bot and
the worker apply pending migrations at start (`MIGRATE_ON_START`, default `true`); several
processes may start at once, since each migration runs in a transaction that first takes an
advisory lock and checks `schema_migrations` again.

`tools/migrate` checks and rolls back by hand, with the same `DATABASE_URL`:

```sh
make migrate ARGS=status    # applied and pending versions
make migrate ARGS=up
make migrate ARGS='down 1'  # roll back the newest migration
```

To add a migration: write both files with the next number, add it to `store.migrations`, and
make sure `down` undoes `up` exactly; `store/pg_test.v` applies, rolls back and applies again
in CI.

## Tests

`store/pg_test.v` runs against `ATREUS_TEST_DATABASE_URL` and skips when it is unset. It
migrates that database down and up, so never point it at data you care about. CI starts a
`postgres:17` service for it.

```sh
docker run -d --name atreus-dev-pg -e POSTGRES_USER=atreus -e POSTGRES_PASSWORD=atreus \
  -p 127.0.0.1:55432:5432 postgres:17-alpine
docker exec atreus-dev-pg createdb -U atreus atreus_test
ATREUS_TEST_DATABASE_URL='postgres://atreus:atreus@127.0.0.1:55432/atreus_test?sslmode=disable' \
  make test
```

Retention periods and what deleting a user removes are in [privacy.md](privacy.md).
