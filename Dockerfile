# syntax=docker/dockerfile:1
# Builds `bot`, `worker` and `web` with the toolchain pinned in toolchain.env.
#   docker build --target toolchain -t atreus-toolchain .   # V, veyfert and resvg only
#   docker build -t atreus .                                # runtime image with the binaries

FROM debian:bookworm-slim AS toolchain
RUN apt-get update && apt-get install -y --no-install-recommends \
		ca-certificates curl git make gcc libc6-dev libssl-dev libpq-dev pkg-config zlib1g-dev \
	&& rm -rf /var/lib/apt/lists/*
ENV ATREUS_TOOLCHAIN=/opt/atreus-toolchain \
	RUSTUP_HOME=/opt/rustup CARGO_HOME=/opt/cargo
WORKDIR /src
COPY toolchain.env ./
COPY tools/bootstrap.sh tools/env.sh tools/
# Rust only builds resvg (ADR-003); the binaries link it statically.
RUN . ./toolchain.env \
	&& curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
		| sh -s -- -y --no-modify-path --profile minimal --default-toolchain "$RUST_VERSION" \
	&& PATH=/opt/cargo/bin:$PATH tools/bootstrap.sh
ENV PATH=/opt/atreus-toolchain/v:$PATH \
	VFLAGS="-path @vlib|@vmodules|/opt/atreus-toolchain/vlibs" \
	ATREUS_RESVG=/opt/atreus-toolchain/resvg

FROM toolchain AS build
COPY . .
# migrate rolls a release's schema back by hand (docs/operations.md).
RUN mkdir -p /out && v -prod -o /out/bot cmd/bot && v -prod -o /out/worker cmd/worker \
	&& v -prod -o /out/web cmd/web && v -prod -o /out/migrate tools/migrate
# The website, with compressed copies beside the text files; web sends those when it can.
RUN cp -r site /out/site && rm /out/site/README.md \
	&& find /out/site -type f \( -name '*.html' -o -name '*.css' -o -name '*.svg' \) -exec gzip -9 -k -n {} +

FROM debian:bookworm-slim AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libssl3 libpq5 zlib1g \
	&& rm -rf /var/lib/apt/lists/* \
	&& useradd --system --uid 10001 --home /app atreus \
	&& mkdir -p /data/static && chown atreus /data/static
WORKDIR /app
COPY --from=build /out/bot /out/worker /out/web /out/migrate /app/
COPY --from=build /out/site /app/site
USER atreus
# Data Dragon store (#20): mount one volume for the bot and the worker.
ENV STATIC_DIR=/data/static
VOLUME /data/static
# The command is chosen by the deployment: /app/bot, /app/worker or /app/web.
CMD ["/app/bot"]
