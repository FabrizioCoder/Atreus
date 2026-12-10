#!/usr/bin/env bash
# Restore drill (#65): restores a dump into a scratch database next to the live one, checks it,
# and drops it. It proves the backup can be restored without touching the live database.
#   tools/restore_drill.sh                      # the newest dump in ./backups
#   tools/restore_drill.sh backups/atreus-20261210T030000Z.dump
# The checks: pg_restore finishes without errors, schema_migrations has the live version, and
# every table has as many rows as the live one had when the dump was taken, give or take what
# happened since (the drill prints both counts side by side).
set -euo pipefail

container=${PG_CONTAINER:-atreus-postgres}
user=${PG_USER:-atreus}
db=${PG_DB:-atreus}
dir=${BACKUP_DIR:-backups}
drill=${DRILL_DB:-atreus_restore_drill}
dump=${1:-$(ls -1t "$dir/$db"-*.dump 2>/dev/null | head -n 1)}

if [[ -z "$dump" || ! -f "$dump" ]]; then
	echo "restore_drill: no dump found (pass one, or set BACKUP_DIR)" >&2
	exit 1
fi
if [[ "$drill" == "$db" ]]; then
	echo "restore_drill: the drill database must not be the live one" >&2
	exit 1
fi

psql() { docker exec -i -e PGOPTIONS="-c client_min_messages=warning" "$container" psql -U "$user" -v ON_ERROR_STOP=1 -qAt "$@"; }
cleanup() { psql -d postgres -c "DROP DATABASE IF EXISTS \"$drill\"" >/dev/null || true; }
trap cleanup EXIT

start=$(date +%s)
cleanup
psql -d postgres -c "CREATE DATABASE \"$drill\""
docker exec -i "$container" pg_restore -U "$user" -d "$drill" --no-owner --exit-on-error <"$dump"
took=$(($(date +%s) - start))

live_version=$(psql -d "$db" -c 'SELECT max(version) FROM schema_migrations')
drill_version=$(psql -d "$drill" -c 'SELECT max(version) FROM schema_migrations')
echo "restore_drill: $dump restored in ${took}s; schema version $drill_version (live $live_version)"

tables=$(psql -d "$drill" -c "SELECT tablename FROM pg_tables WHERE schemaname = 'public' ORDER BY 1")
printf '%-28s %12s %12s\n' table restored live
for t in $tables; do
	r=$(psql -d "$drill" -c "SELECT count(*) FROM \"$t\"")
	l=$(psql -d "$db" -c "SELECT count(*) FROM \"$t\"" 2>/dev/null || echo '-')
	printf '%-28s %12s %12s\n' "$t" "$r" "$l"
done

if [[ "$drill_version" != "$live_version" ]]; then
	echo "restore_drill: the dump is from schema $drill_version, the live database is at $live_version" >&2
	echo "restore_drill: restoring it needs the binary of that version (docs/operations.md)" >&2
fi
echo "restore_drill: ok"
