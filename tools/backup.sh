#!/usr/bin/env bash
# Backs up the Atreus database (#65): a compressed pg_dump of the PostgreSQL container, checked
# with pg_restore --list, with the oldest dumps pruned. Run it on the host that runs the stack,
# from cron for example (docs/operations.md):
#   tools/backup.sh                       # into ./backups, keeps the newest 14
#   BACKUP_DIR=/home/atreus/backups KEEP=30 tools/backup.sh
# PG_CONTAINER, PG_USER and PG_DB pick the container and database (default atreus-postgres,
# atreus, atreus). Nothing here reads or prints a password: pg_dump runs inside the container.
set -euo pipefail

container=${PG_CONTAINER:-atreus-postgres}
user=${PG_USER:-atreus}
db=${PG_DB:-atreus}
dir=${BACKUP_DIR:-backups}
keep=${KEEP:-14}

mkdir -p "$dir"
chmod 700 "$dir"
stamp=$(date -u +%Y%m%dT%H%M%SZ)
out="$dir/$db-$stamp.dump"
tmp="$out.partial"
trap 'rm -f "$tmp"' EXIT

docker exec "$container" pg_dump -U "$user" -d "$db" --format=custom --compress=6 >"$tmp"
# A dump pg_restore cannot list is not a backup.
docker exec -i "$container" pg_restore --list >/dev/null <"$tmp"
chmod 600 "$tmp"
mv "$tmp" "$out"
echo "backup: $out ($(du -h "$out" | cut -f1))"

# Keep the newest $keep dumps of this database.
mapfile -t old < <(ls -1t "$dir/$db"-*.dump 2>/dev/null | tail -n +"$((keep + 1))")
for f in "${old[@]}"; do
	rm -f -- "$f"
	echo "backup: pruned $f"
done
