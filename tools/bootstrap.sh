#!/usr/bin/env bash
# Installs the pinned toolchain from toolchain.env into .toolchain/ (or $ATREUS_TOOLCHAIN):
#   .toolchain/v                V at V_COMMIT, bootstrapped from vc at VC_COMMIT
#   .toolchain/vlibs/veyfert    veyfert at VEYFERT_COMMIT
#   .toolchain/resvg            libresvg.a and resvg.h, built with cargo at RESVG_COMMIT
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
	# Plain `make` pulls the newest vc, so the pinned V would stop building one day. local=1
	# keeps the vc checked out here, but also skips TCC, which is fetched first.
	checkout "$VC_REPO" "$VC_COMMIT" "$dest/v/vc" || true
	make -C "$dest/v" --quiet fresh_tcc >/dev/null
	make -C "$dest/v" --quiet local=1 >/dev/null
fi
checkout "$VEYFERT_REPO" "$VEYFERT_COMMIT" "$dest/vlibs/veyfert" || true
if checkout "$RESVG_REPO" "$RESVG_COMMIT" "$dest/resvg-src" || [ ! -f "$dest/resvg/lib/libresvg.a" ]; then
	command -v cargo >/dev/null || {
		echo "cargo is needed to build resvg: https://rustup.rs" >&2
		exit 1
	}
	# The cards embed their fonts; system-fonts is only compiled in because the C API needs it.
	(cd "$dest/resvg-src" && cargo build --quiet --release --locked -p resvg-capi \
		--no-default-features --features text,system-fonts,raster-images)
	mkdir -p "$dest/resvg/lib" "$dest/resvg/include"
	cp "$dest/resvg-src/target/release/libresvg.a" "$dest/resvg/lib/"
	cp "$dest/resvg-src/crates/c-api/resvg.h" "$dest/resvg/include/"
	# The build directory is about 1 GB; only the library is needed.
	rm -rf "$dest/resvg-src/target"
fi

"$dest/v/v" version
echo "veyfert $(git -C "$dest/vlibs/veyfert" rev-parse --short HEAD)"
echo "resvg $(git -C "$dest/resvg-src" rev-parse --short HEAD)"
echo "Now run: . tools/env.sh"
