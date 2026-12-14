#!/usr/bin/env bash
# Watches the production stack and posts to a Discord webhook when something breaks, and again
# when it recovers (docs/operations.md#alerts). Run it on the host every minute, from cron: it
# works from outside the containers, so it still speaks when the bot cannot.
#   tools/watchdog.sh          # one round
#   tools/watchdog.sh --test   # post a test message
# The webhook's URL is a secret (whoever has it can post): it lives alone in WEBHOOK_FILE, mode
# 600, and reaches curl on stdin, because arguments show in the process list of a shared host.
set -euo pipefail

webhook_file=${WEBHOOK_FILE:-$HOME/atreus/watchdog.webhook}
state=${STATE_DIR:-$HOME/watchdog}
backups=${BACKUP_DIR:-$HOME/backups}
services=${SERVICES:-bot worker web postgres redis}
min_free_gb=${MIN_FREE_GB:-20}
max_backup_hours=${MAX_BACKUP_HOURS:-26}
# Rounds in a row a service must fail first: a deploy or a shard that reconnects is not an alert.
patience=${PATIENCE:-3}

umask 077
mkdir -p "$state"
exec 9>"$state/lock"
flock -n 9 || exit 0 # the last round is still running

# post sends a message; it fails when Discord did not take it.
post() {
	local url
	url=$(tr -d '[:space:]' <"$webhook_file")
	[[ "$url" == https://* ]] || { echo "watchdog: no webhook URL in $webhook_file" >&2; return 1; }
	jq -nc --arg text "${1:0:1900}" \
		'{username: "Atreus watchdog", content: $text, allowed_mentions: {parse: []}}' >"$state/message"
	printf 'url = "%s"\n' "$url" | curl --config - --silent --show-error --fail --max-time 15 \
		--output /dev/null --header 'Content-Type: application/json' --data-binary "@$state/message"
}

if [[ "${1:-}" == --test ]]; then
	post "🔵 Test message: the Atreus watchdog can post here."
	echo "watchdog: test message sent"
	exit 0
fi

messages=()
declare -A if_sent # state files to write only once Discord has the message

# check records one condition: `problem` is empty when all is well. It alerts after `rounds`
# bad rounds in a row, once, and says when it is over.
check() {
	local id=$1 rounds=$2 problem=$3 fails=0 alerted=0
	if [[ -f "$state/$id" ]]; then read -r fails alerted <"$state/$id" || true; fi
	if [[ -n "$problem" ]]; then
		fails=$((fails + 1))
		echo "$fails $alerted" >"$state/$id"
		if ((alerted == 0 && fails >= rounds)); then
			messages+=("🔴 $problem")
			if_sent[$id]="$fails 1"
		fi
	elif ((alerted == 1)); then
		messages+=("🟢 **$id** is fine again, after about $fails min.")
		if_sent[$id]="0 0"
	else
		echo "0 0" >"$state/$id"
	fi
}

alerted() { [[ -f "$state/$1" ]] && [[ "$(cut -d' ' -f2 "$state/$1")" == 1 ]]; }

# restarts reports a container that Docker had to restart since the last round, at most once an
# hour. A deploy makes a new container, which starts again from 0.
restarts() {
	local name=$1 id=$2 count=$3 old_id='' old_count=0 last=0 now
	now=$(date +%s)
	if [[ -f "$state/$name.restarts" ]]; then read -r old_id old_count last <"$state/$name.restarts" || true; fi
	[[ "$id" == "$old_id" ]] || old_count=0
	if ((count > old_count && now - last >= 3600)); then
		messages+=("🟠 **$name** stopped by itself and Docker started it again ($count restarts so far).")
		if_sent[$name.restarts]="$id $count $now"
	elif ((count <= old_count)); then
		echo "$id $count $last" >"$state/$name.restarts"
	fi
}

# answers prints /readyz and /metrics of a process. They listen on the container's loopback.
answers() {
	timeout 25 docker exec "$1" timeout 20 bash -c '
		for page in readyz metrics; do
			exec 3<>/dev/tcp/127.0.0.1/$0 || exit 1
			printf "GET /%s HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n" $page >&3
			cat <&3
			exec 3>&-
		done' "$2" 2>/dev/null | tr -d '\r' || true
}

rejected=0 # answers of Riot that refuse the key
for service in $services; do
	name=atreus-$service
	# jq and not --format: a template fails on containers that have no health check.
	found=$(timeout 20 docker inspect "$name" 2>/dev/null \
		| jq -r '.[0] // empty | "\(.Id) \(.RestartCount) \(.State.Status) \(.State.Health.Status // "none")"') || found=''
	problem=''
	if [[ -z "$found" ]]; then
		problem="**$name** does not exist, or Docker does not answer."
	else
		read -r id count status health <<<"$found"
		restarts "$name" "$id" "$count"
		if [[ "$status" != running ]]; then
			problem="**$name** is not running ($status)."
		elif [[ "$health" == unhealthy ]]; then
			problem="**$name** is running but fails its health check."
		fi
	fi
	port=''
	case $service in bot) port=9100 ;; worker) port=9101 ;; esac
	if [[ -z "$problem" && -n "$port" ]]; then
		out=$(answers "$name" "$port")
		failing=$(grep '^FAIL' <<<"$out" | sed -E 's/^FAIL +//; s#://[^ ]*@#://***@#g' | head -5 | paste -sd ';' || true)
		if [[ "$out" != 'HTTP/1.1 '* ]]; then
			problem="**$name** is running but does not answer."
		elif [[ -n "$failing" ]]; then
			problem="**$name** is not ready: ${failing:0:400}"
		fi
		n=$(awk '/^riot_requests_total\{.*status="(401|403)"/ { n += $NF } END { printf "%d", n }' <<<"$out")
		rejected=$((rejected + n))
	fi
	check "$name" "$patience" "$problem"
done

# A key Riot refuses keeps refusing: the count grows every round while there are calls.
before=0
if [[ -f "$state/rejected" ]]; then read -r before <"$state/rejected" || true; fi
echo "$rejected" >"$state/rejected"
problem=''
if ((rejected > before)); then
	problem='**Riot** refuses the API key (401 or 403): it may have expired or been replaced.'
fi
check riot-key "$patience" "$problem"

# Once it alerts, the disk needs 2 GB over the limit to count as fine: no alert every few minutes.
free_gb=$(df -Pk "$backups" | awk 'NR == 2 { printf "%d", $4 / 1048576 }' || true)
limit=$min_free_gb
if alerted disk; then limit=$((limit + 2)); fi
problem=''
if ((${free_gb:-0} < limit)); then problem="**Disk**: only ${free_gb:-0} GB free on the host."; fi
check disk 2 "$problem"

problem=''
if [[ -z "$(find "$backups" -maxdepth 1 -name 'atreus-*.dump' -mmin "-$((max_backup_hours * 60))" -print -quit)" ]]; then
	problem="**Backup**: no new copy of the database in $max_backup_hours hours (backup.log says why)."
fi
check backup 1 "$problem"

if ((${#messages[@]} > 0)); then
	text=$(printf '%s\n' "${messages[@]}")
	# Unsent messages are tried again next round, since their state is not written.
	post "$text"
	for id in "${!if_sent[@]}"; do echo "${if_sent[$id]}" >"$state/$id"; done
fi
