# Toolchain

Atreus builds with exact commits of V, veyfert and resvg, pinned in one place:
[`toolchain.env`](../toolchain.env). veyfert is 0.x and needs V master, so an unpinned build
breaks without warning. resvg renders the image cards
([ADR-0003](adr/0003-card-renderer.md)) and is linked statically.

## Set up a machine

Needs git, make, a C compiler, OpenSSL, libpq and zlib headers (Debian/Ubuntu:
`apt install git make gcc libssl-dev libpq-dev zlib1g-dev pkg-config`), and Rust 1.85 or later
([rustup](https://rustup.rs)) to build resvg.

```sh
tools/bootstrap.sh     # builds V into .toolchain/v, checks out veyfert, builds .toolchain/resvg
. tools/env.sh         # pinned V first on PATH; VFLAGS and ATREUS_RESVG point at the pins
make build             # bin/bot, bin/worker and bin/web
make ci                # everything CI runs
```

Or with Docker only: `docker build --target toolchain -t atreus-toolchain .` gives an image with
the same toolchain, and `docker build -t atreus .` the runtime image with the binaries.

`.toolchain/` is ignored by git. `tools/bootstrap.sh` is idempotent: it only rebuilds when a pin
changed.

## Upgrade procedure

1. Pick the new commits. For V, prefer the commit veyfert's CI last passed with (the run log of
   `vlang/setup-v` prints it); for veyfert, a commit on `main` with green CI; for resvg, a
   release tag.
2. Change `V_COMMIT`, `VEYFERT_COMMIT` and/or `RESVG_COMMIT` in `toolchain.env`, and the comment
   next to them. `VC_COMMIT` moves with `V_COMMIT`: take the last commit of
   [vlang/vc](https://github.com/vlang/vc/commits/master) before it (each message names the V
   commit it was made from). A resvg release that raises its minimum Rust also needs `RUST_VERSION`.
3. Run `tools/bootstrap.sh && make ci`. Read veyfert's `CHANGELOG.md` between the two commits
   and fix what changed.
4. Open a pull request titled `chore: upgrade V to <short> and veyfert to <short>`. CI builds
   with the new pins; the Docker image rebuilds from them.
5. Never upgrade the toolchain in the same pull request as a feature.
