# Security

See also [SECURITY.md](../SECURITY.md) for reporting vulnerabilities.

## Secrets handling

- Secrets come only from the environment or from secret files (`NAME_FILE`); see
  [configuration.md](configuration.md). They are never committed: `.env` is ignored by git and
  CI runs [gitleaks](https://github.com/gitleaks/gitleaks) on every push and pull request, with
  rules for Riot API keys and Discord bot tokens (`.gitleaks.toml`). A finding fails the build.
- In code a credential is a `config.Secret`: it prints as `[redacted]` and its value is reached
  only through `reveal()`, at the one place that sends it. A compile-fail test
  (`tests/compile_fail/secret_value_is_private.v`) keeps the field private.
- Every log line and every error message that reaches a log goes through `config.redact`, which
  removes every registered secret and anything shaped like a Riot key (`RGAPI-…`) or a Discord
  token, registered or not.
- The Riot key travels only in the `X-Riot-Token` header, never in a URL, so it cannot appear in
  request logs or traces.

## Rotating the Riot API key

The key is read from `RIOT_API_KEY_FILE` and the file is checked every 30 seconds, so a rotation
needs no deployment:

1. In the [Riot Developer Portal](https://developer.riotgames.com/), regenerate the key of the
   Atreus product.
2. Write the new key to the secret file (for example, update the Docker or Kubernetes secret
   mounted at `RIOT_API_KEY_FILE`). Every process picks it up within 30 seconds and logs
   `riot key rotated` (without the key).
3. Watch `/metrics` for `riot_requests_total{status="401"}` and `{status="403"}`: they must stay
   flat. If they rise, the file holds a wrong key.

With `RIOT_API_KEY` set directly in the environment, rotation needs a restart of every process.

## Leaked secrets

Treat any exposure (a commit, an issue, a log, a screenshot) as a compromise:

1. **Rotate first**: Discord token in the Developer Portal (**Bot → Reset Token**), Riot key as
   above, database and Redis passwords at the provider.
2. Remove the secret from where it leaked. Rewriting git history does not un-leak it, so the
   rotation is what matters.
3. Report it privately as [SECURITY.md](../SECURITY.md) describes.

## Threat model

Reviewed for [#64](https://github.com/FabrizioCoder/Atreus/issues/64), 2026-12-10. Review it
again whenever a change adds an entry point, a secret or a new kind of stored data.

**What is worth protecting**

1. The Discord bot token. With it, someone can act as the bot in every server it is in.
2. The Riot API key. Abusing it gets the product's key revoked, and the policies apply to its owner.
3. Users' data: linked Riot accounts, settings, tracking, Lane Check, history
   ([privacy.md](privacy.md)).
4. Availability: commands answering within their SLOs ([performance.md](performance.md)).

**Entry points**

- **Discord gateway events.** This is the only way users reach Atreus: slash commands,
  buttons, menus, modals and autocomplete. No public HTTP endpoint exists, and interactions
  come over the gateway connection the bot opened.
- **Answers from Riot and Data Dragon.** This data is external and only partly trusted.
- **Health server.** `/healthz`, `/readyz` and `/metrics` bind to 127.0.0.1 by default. In the
  production compose file no port is published.
- **The operator.** Environment, secret files, the host and the database.

**Threats and what stops them**

| Threat | Mitigation | Left over |
|---|---|---|
| Token or key leaks through git, logs or errors | Secret files, `config.Secret`, `config.redact` on every log line, gitleaks in CI (above) | A compromised host reads them; rotate as above |
| A user pings @everyone or roles through a Riot ID, a summoner name or any echoed text | Every message is sent with `no_mentions()` unless it names the users to ping (`commands/safe.v`); `mentions_test.v` covers it | None known |
| Markup injection into cards: a Riot ID with `<`, `&` or quotes | Every text and attribute goes through `render.esc`. Cards never load from the network: images are local files or data URIs | resvg parsing bugs; it is pinned and updated deliberately (below) |
| SQL injection | Only parameterized statements. `tools/check_sql.vsh` fails CI when a statement is built from a variable | None known |
| A member changes server settings without the right | `/track`, `/alerts` and `/settings` need **Manage Server**; `/rankroles` setup checks Manage Server and the bot's Manage Roles | Server admins choose who has those permissions |
| A user or a server floods commands to burn the Riot budget or the CPU | A per-user, per-command cooldown in Redis (5 uses per minute on most commands, scaled by `COOLDOWN_SCALE`). A per-server budget, 120 commands a minute by default (`GUILD_COMMANDS_PER_MINUTE`). Operator blocklists of users and servers (`BLOCKED_USER_IDS`, `BLOCKED_GUILD_IDS`). All are tested in `commands/defaults_test.v`. Riot calls take rate-limit slots, and background work leaves 30% of each window to commands. Renders are cached for 15 minutes | Many accounts in many servers can still fill the interactive share; they get "Riot is busy", and the key is never banned. Cooldowns fail open when Redis is down. Blocklists need a restart to change |
| One server tracks thousands of accounts | 25 tracked accounts per server (#52); the budget guard slows tracking before it reaches the commands' share | None known |
| Unwanted DMs | Lane Check DMs only users who turned it on, once per game; `/lanecheck enabled:False` stops it | None known |
| Bad input: very long or malformed Riot IDs and text | `input` validates Riot IDs (length, characters, tag), escapes Markdown and neutralizes `@` in echoed text, and truncates long text by characters | Discord caps a string option at 6000 characters |
| Data kept longer than needed | Retention job ([privacy.md](privacy.md)); `/privacy` deletes a user's data on request | Backups keep it until they rotate out ([operations.md](operations.md#backups)) |
| Container escape or lateral movement on a shared host | Runtime image as uid 10001, no published ports, an internal network for the databases, nothing mounted but the static data volume | The Docker daemon itself |

**Abuse of Atreus by its operator.** Atreus stores no Riot IDs in the statistics tables, has no
command that searches users across servers, and does not sell or share data. The Riot policy
review is [riot-policy.md](riot-policy.md).

## Dependency review

Atreus has few dependencies, and each is pinned:

| Dependency | Pinned in | What it does | Review on update |
|---|---|---|---|
| V compiler and standard library | `toolchain.env` (commit) | Language, HTTP, TLS (OpenSSL), JSON | Changelog; full CI including `make race` |
| veyfert | `toolchain.env` (commit) | Discord gateway and REST | Diff of the gateway, REST and interaction code |
| resvg | `toolchain.env` (commit, v0.50.0) | Renders the SVG cards | Release notes for parser fixes; `make previews` |
| Rust | `toolchain.env` | Builds resvg only; nothing Rust runs at runtime besides resvg | — |
| Debian bookworm-slim | `Dockerfile` | Base image, libssl3, libpq5, zlib | Rebuild monthly for security updates |
| PostgreSQL 17, Redis 7 | compose files | Storage | Minor updates as released |
| Grafana, Prometheus | `compose.yaml` (dev only) | Dashboard | Not in production |

Procedure:

1. Upgrade only through `toolchain.env` and [toolchain.md](toolchain.md).
2. Read the upstream diff, or its release notes, for changes to network, parsing or crypto code.
3. Let CI run everything, then check the cards with `make previews`.
4. Rebuild the image at least once a month, even without code changes, so the base packages
   pick up their security fixes.
