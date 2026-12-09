#!/usr/bin/env bash
# Measures what the shared cache costs in Redis, per cached type (#14). Run it against a Redis
# that a running bot has filled:
#   tools/cache_memory.sh redis://127.0.0.1:56379/0
# It needs redis-cli on PATH, or REDIS_CLI="docker exec -i <container> redis-cli".
set -euo pipefail
url=${1:-${REDIS_URL:-redis://127.0.0.1:6379/0}}
cli=${REDIS_CLI:-redis-cli -u $url}

measure() { # pattern label
	local n=0 mem=0 len=0
	while read -r k; do
		[ -z "$k" ] && continue
		m=$($cli MEMORY USAGE "$k" </dev/null)
		l=$($cli STRLEN "$k" </dev/null)
		n=$((n + 1)); mem=$((mem + m)); len=$((len + l))
	done < <($cli --scan --pattern "$1")
	if [ "$n" -gt 0 ]; then
		printf '%-10s %6d keys  avg %5d B in Redis  avg %5d B of JSON\n' "$2" "$n" $((mem / n)) $((len / n))
	else
		printf '%-10s      0 keys\n' "$2"
	fi
}

measure 'atreus:dc:guild:*' guild
measure 'atreus:dc:channel:*' channel
measure 'atreus:dc:role:*' role
measure 'atreus:gw:session:*' session
measure 'atreus:commands:stamp:*' stamp
