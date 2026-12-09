#!/usr/bin/env bash
# Runs one soak group under a supervisor that records every exit (crash) and restarts it.
# Usage: run.sh <binary> <label> <start> <end> <total> [gateway_url]
# Needs DISCORD_TOKEN, and SOAK_CHANNEL + DISCORD_TEST_GUILD_ID for the load, in the environment.
set -u
bin=$1 label=$2 start=$3 end=$4 total=$5 gw=${6:-}
out=${SOAK_DIR:-soak-results}/${label}.jsonl
mkdir -p "$(dirname "$out")"
deadline=$(( $(date +%s) + ${SOAK_SECONDS:-86400} ))
while [ "$(date +%s)" -lt "$deadline" ]; do
	SOAK_OUT=$out SOAK_LABEL=$label SOAK_START=$start SOAK_END=$end SOAK_TOTAL=$total \
		SOAK_GATEWAY_URL=$gw timeout --signal=TERM $(( deadline - $(date +%s) )) "$bin" \
		2>>"${out%.jsonl}.stderr"
	code=$?
	[ "$code" -eq 124 ] && break # the deadline, not a crash
	printf '{"ts":"%s","label":"%s","kind":"exit","code":%d}\n' "$(date -u +%FT%TZ)" "$label" "$code" >>"$out"
	sleep 5
done
printf '{"ts":"%s","label":"%s","kind":"end"}\n' "$(date -u +%FT%TZ)" "$label" >>"$out"
