# Toolchain

Atreus builds with exact commits of V and veyfert, pinned in one place:
[`toolchain.env`](../toolchain.env). veyfert is 0.x and needs V master, so an unpinned build
breaks without warning.

## Set up a machine

Needs git, make, a C compiler, OpenSSL and libpq headers (Debian/Ubuntu:
`apt install git make gcc libssl-dev libpq-dev pkg-config`).

```sh
tools/bootstrap.sh     # builds the pinned V into .toolchain/v and checks out veyfert
. tools/env.sh         # pinned V first on PATH; VFLAGS points V at the pinned veyfert
make build             # bin/bot and bin/worker
make ci                # everything CI runs
```

Or with Docker only: `docker build --target toolchain -t atreus-toolchain .` gives an image with
the same toolchain, and `docker build -t atreus .` the runtime image with both binaries.

`.toolchain/` is ignored by git. `tools/bootstrap.sh` is idempotent: it only rebuilds when a pin
changed.

## Upgrade procedure

1. Pick the new commits. For V, prefer the commit veyfert's CI last passed with (the run log of
   `vlang/setup-v` prints it); for veyfert, a commit on `main` with green CI.
2. Change `V_COMMIT` and/or `VEYFERT_COMMIT` in `toolchain.env`, and the comment next to them.
3. Run `tools/bootstrap.sh && make ci`. Read veyfert's `CHANGELOG.md` between the two commits
   and fix what changed.
4. Open a pull request titled `chore: upgrade V to <short> and veyfert to <short>`. CI builds
   with the new pins; the Docker image rebuilds from them.
5. Never upgrade the toolchain in the same pull request as a feature.
