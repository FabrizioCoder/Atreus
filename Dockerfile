# syntax=docker/dockerfile:1
# Builds `bot` and `worker` with the toolchain pinned in toolchain.env.
#   docker build --target toolchain -t atreus-toolchain .   # V + veyfert only, used by CI
#   docker build -t atreus .                                # runtime image with both binaries

FROM debian:bookworm-slim AS toolchain
RUN apt-get update && apt-get install -y --no-install-recommends \
		ca-certificates git make gcc libc6-dev libssl-dev libpq-dev pkg-config \
	&& rm -rf /var/lib/apt/lists/*
ENV ATREUS_TOOLCHAIN=/opt/atreus-toolchain
WORKDIR /src
COPY toolchain.env ./
COPY tools/bootstrap.sh tools/env.sh tools/
RUN tools/bootstrap.sh
ENV PATH=/opt/atreus-toolchain/v:$PATH \
	VFLAGS="-path @vlib|@vmodules|/opt/atreus-toolchain/vlibs"

FROM toolchain AS build
COPY . .
RUN mkdir -p /out && v -prod -o /out/bot cmd/bot && v -prod -o /out/worker cmd/worker

FROM debian:bookworm-slim AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libssl3 libpq5 \
	&& rm -rf /var/lib/apt/lists/* \
	&& useradd --system --uid 10001 --home /app atreus
WORKDIR /app
COPY --from=build /out/bot /out/worker /app/
USER atreus
# The command is chosen by the deployment: /app/bot or /app/worker.
CMD ["/app/bot"]
