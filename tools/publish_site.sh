#!/usr/bin/env bash
# Publishes site/ on Vercel, as it is in the current commit (docs/operations.md).
#   tools/publish_site.sh          a production build without the public address, to check it
#   tools/publish_site.sh --live   the public address; only for a commit that is on origin/main
# Reads VERCEL_TOKEN from the environment or .env. Prints the address of the deployment.
set -euo pipefail
cd "$(dirname "$0")/.."
project=${VERCEL_PROJECT:-atreus-bot}
read -ra vercel <<<"${VERCEL_CLI:-npx --yes vercel@69.2.0}"

args=(--prod --skip-domain)
case "${1:-}" in
'') ;;
--live)
	git fetch --quiet origin main
	git merge-base --is-ancestor HEAD origin/main || {
		echo "publish_site: HEAD is not on origin/main; merge it first" >&2
		exit 1
	}
	args=(--prod)
	;;
*)
	echo "usage: tools/publish_site.sh [--live]" >&2
	exit 2
	;;
esac

if [ -z "${VERCEL_TOKEN:-}" ] && [ -f .env ]; then
	VERCEL_TOKEN=$(sed -n 's/^VERCEL_TOKEN=//p' .env)
fi
: "${VERCEL_TOKEN:?set VERCEL_TOKEN (vercel.com/account/tokens)}"
# In the environment, not in an argument, which other users of the host could read.
export VERCEL_TOKEN VERCEL_TELEMETRY_DISABLED=1

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
git archive HEAD site deploy/vercel.json | tar -x -C "$dir"
mv "$dir/deploy/vercel.json" "$dir/site/"
rm "$dir/site/README.md" # for whoever edits the site
"${vercel[@]}" deploy "$dir/site" --project "$project" --create-if-missing --yes "${args[@]}"
