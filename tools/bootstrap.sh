#!/usr/bin/env bash
# Installs the pinned toolchain from toolchain.env into .toolchain/ (or $ATREUS_TOOLCHAIN):
#   .toolchain/v                V, built at V_COMMIT
#   .toolchain/vlibs/veyfert    veyfert at VEYFERT_COMMIT
# Re-running it is cheap: it only fetches and rebuilds what does not match the pins.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=/dev/null
. "$root/toolchain.env"
dest=${ATREUS_TOOLCHAIN:-$root/.toolchain}
mkdir -p "$dest/vlibs"

checkout() { # repo commit dir
	if [ ! -d "$3/.git" ]; then
		git clone --quiet --filter=blob:none "$1" "$3"
	fi
	if [ "$(git -C "$3" rev-parse HEAD)" != "$2" ]; then
		git -C "$3" fetch --quiet origin "$2" 2>/dev/null || git -C "$3" fetch --quiet origin
		git -C "$3" -c advice.detachedHead=false checkout --quiet "$2"
		return 0
	fi
	return 1
}

if checkout "$V_REPO" "$V_COMMIT" "$dest/v" || [ ! -x "$dest/v/v" ]; then
	make -C "$dest/v" --quiet >/dev/null
fi
checkout "$VEYFERT_REPO" "$VEYFERT_COMMIT" "$dest/vlibs/veyfert" || true

"$dest/v/v" version
echo "veyfert $(git -C "$dest/vlibs/veyfert" rev-parse --short HEAD)"
echo "Now run: . tools/env.sh"
