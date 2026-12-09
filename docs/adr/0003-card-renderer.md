# ADR-0003: resvg, linked into the binaries, renders the image cards

## Status
Accepted (2026-12-09).

## Context
Atreus answers with generated image cards instead of embeds
([#15](https://github.com/FabrizioCoder/Atreus/issues/15)). V has no mature 2D canvas, so the
cards are SVG templates filled with data and rasterized to PNG. The issue left two options:

1. resvg (Rust) called through its C API from V, inside `bot` and `worker`.
2. A renderer sidecar (resvg-js, or satori + resvg) called over HTTP.

Requirements: fonts embedded so cards look the same everywhere, no hot-linked images, rendered
pages cached in Redis, text measured so long Riot IDs can be cut with an ellipsis, and a p95
render time we can write into the SLOs.

## Decision
resvg's C API, linked statically into the binaries.

- `tools/bootstrap.sh` builds `libresvg.a` from the commit pinned in `toolchain.env`
  (v0.50.0, `cargo build --locked`, features `text`, `system-fonts`, `raster-images`). Rust is a
  build dependency only; the runtime image gains nothing but zlib, which Debian always ships.
- `render/` owns the bindings (`resvg.c.v`), loads the five font files embedded with
  `$embed_file` into resvg's font database once per process, and measures text with the same
  font files (`render/font.v` reads their `cmap` and `hmtx` tables) to fit and wrap strings.
- PNGs are encoded in V over zlib (`render/png.v`): about five times faster than
  stb_image_write, which V ships, and smaller files.
- Images in cards are local files or data URIs. resvg never fetches URLs, which enforces the
  no hot-linking rule.
- `render.Cache` keeps rendered pages in Redis under
  `(command, hash of args, page, data version, locale)` for 15 minutes.

## Alternatives considered
- **Sidecar over HTTP.** Its own deploy, health checks and scaling, a network hop per card, and a
  second place where fonts and assets must be kept in sync. satori would also need a JS layout
  model next to our SVG templates. Its one advantage, isolating a renderer crash, does not apply:
  resvg is memory-safe Rust and returns errors for bad input.
- **A pure V rasterizer.** None handles text shaping, gradients and clipping well enough today.
- **Embeds or Components v2 text only.** Rejected by the design decision in #15.

## Consequences
- Building needs cargo (Rust ≥ 1.85). The Dockerfile installs `RUST_VERSION`; CI uses the
  runner's Rust. A missing cargo fails `tools/bootstrap.sh` with a pointer to rustup.
- Upgrading resvg is a pin change in `toolchain.env` and a re-run of `tools/bootstrap.sh`
  ([toolchain.md](../toolchain.md)).
- tcc cannot link the Rust library, so V falls back to the system C compiler for anything that
  imports `render` (it prints a warning and goes on).
- Render time is dominated by large images (splash art): decoding and resampling the splash is
  most of the cost. The measurements and the SLO are in [rendering.md](../rendering.md).

## Revisit when
- p95 render time stays over the SLO after the splash images are stored at card size (#20).
- We need a renderer feature resvg lacks (for example, a font feature or filter it does not
  support).
