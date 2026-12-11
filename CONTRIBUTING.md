# Contributing to Atreus

Thanks for helping. Atreus is in the planning stage, so most contributions start from an issue.

## Workflow

1. Pick an issue, preferably one in the lowest open milestone. Comment on it so work isn't duplicated.
2. Check its **Depends on** list. Don't start work whose dependencies are still open.
3. Branch from `main`, keep the change focused on that issue and link it in the pull request.
4. Run formatting, build and tests locally before opening the PR (see the CI issue for the exact commands).

## Conventions

- Code, comments, issues and docs are in English. User-facing bot text goes through the i18n catalog (es and en) and never into code.
- Architecture changes need an ADR in `docs/adr/` first (see the `adr` issue template).
- Never commit secrets. Use `.env` (ignored by git); `.env.example` documents the variables.
- Every Riot API call goes through the shared client so it respects the rate limiter and the cache.
- V never frees what a closure captures (`fn [x] () {…}`). Code that runs per match, per request or per command uses functions, methods or structs for anything large; closures are fine for what is set up once.

## Labels

- `type:*` says what kind of work it is.
- `P0` blocks everything else, `P1` is needed for v1, `P2` is desirable, `P3` is future.
- `area:*` says which part of the system it touches.

## Security

Report vulnerabilities privately; see [SECURITY.md](SECURITY.md).
