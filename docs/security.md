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
