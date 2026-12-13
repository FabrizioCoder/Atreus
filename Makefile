# Common tasks. Every target uses the pinned toolchain (run tools/bootstrap.sh once first).
SHELL := /bin/bash
ENV := . tools/env.sh &&
BIN := bin
# Our sources only: never descend into .toolchain (V's own tests) or .git.
SRC_DIRS := $(shell find . -mindepth 1 -maxdepth 1 -type d -not -name '.*' -not -name bin -not -name assets -not -name docs -not -name data -not -name deploy -not -name backups -not -name site | sort)
TEST_DIRS = $(shell find $(SRC_DIRS) -name '*_test.v' -exec dirname {} \; | sort -u)

.PHONY: all fmt fmt-check build test race check compile-fail secrets bench-render load-test previews riot-contract migrate ci

all: build

fmt:
	$(ENV) v fmt -w $(SRC_DIRS)

fmt-check:
	$(ENV) v fmt -verify $(SRC_DIRS)

build:
	@mkdir -p $(BIN)
	$(ENV) v -W -o $(BIN)/bot cmd/bot
	$(ENV) v -W -o $(BIN)/worker cmd/worker
	$(ENV) v -W -o $(BIN)/web cmd/web
	$(ENV) v -W -o $(BIN)/soak tools/soak
	$(ENV) v -W -o $(BIN)/migrate tools/migrate

test:
	$(ENV) v test $(TEST_DIRS)

# ThreadSanitizer in GCC 11 / Clang 14 aborts with "unexpected memory mapping" on kernels with
# high ASLR entropy (6.x); running the tests with ASLR off (setarch) avoids it.
NO_ASLR := $(shell command -v setarch >/dev/null 2>&1 && echo "setarch $$(uname -m) --addr-no-randomize")

race:
	$(ENV) $(NO_ASLR) v -race test $(TEST_DIRS)

check:
	$(ENV) v run tools/check_layers.vsh
	$(ENV) v run tools/check_docs.vsh
	$(ENV) v run tools/check_sql.vsh

compile-fail:
	$(ENV) v run tools/run_compile_fail.vsh

secrets:
	docker run --rm -v "$(CURDIR):/repo" ghcr.io/gitleaks/gitleaks:v8.21.2 \
		detect --source /repo --config /repo/.gitleaks.toml --redact --no-banner

# Render time percentiles of the card kit (docs/rendering.md).
bench-render:
	$(ENV) v -prod -o $(BIN)/render_bench tools/render_bench && $(BIN)/render_bench 200

# /profile under load against the fake Riot server, checked against the SLOs (docs/performance.md).
load-test:
	$(ENV) v -prod -o $(BIN)/load_test tools/load_test && $(BIN)/load_test 200 8 120

# Compare the fake Riot server's fixtures with the live API (needs RIOT_API_KEY; docs/riot.md).
riot-contract:
	$(ENV) v run tools/riot_record --check kr 'Hide on bush#KR1'

# Database schema: make migrate ARGS=status (also up, down N; docs/database.md).
migrate:
	$(ENV) v run tools/migrate $(ARGS)

# Every card in both locales as PNG, for pull requests that change how cards look.
previews:
	$(ENV) v -prod run tools/card_preview $(BIN)/previews

ci: fmt-check check build test race compile-fail
