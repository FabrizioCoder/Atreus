# ADR-0001: Gateway with sharding as the Discord connection

## Status
Accepted (2026-12-09). The wss/TLS mitigation is recorded below from the spike in
[#7](https://github.com/FabrizioCoder/Atreus/issues/7)
([report](../spikes/0001-wss-tls-stability.md)).

## Context
Atreus needs gateway events, not only interactions: guild joins and leaves, channel and role
updates for the feed channels and rank roles, and member updates for rank-role sync. veyfert
supports a sharded gateway (several shards per process, shard ranges across processes, resume
across restarts and automatic resharding) and interactions over HTTP.

V's `net.websocket` reads the TLS connection on one thread while other threads write to it
(heartbeats, presence, member requests). Neither TLS backend supports that
([vlang/v#31772](https://github.com/vlang/v/issues/31772)) and veyfert has no workaround. It is
the largest technical risk of the project.

## Decision
- Connect with the **sharded gateway** through veyfert. Each `bot` process owns a contiguous
  shard range (`SHARD_START`, `SHARD_END`, `SHARD_TOTAL`); a single process with no range runs
  every shard and follows Discord's recommendation through veyfert's resharding.
- Command handlers stay **transport-agnostic**: they receive a veyfert context and never touch the
  gateway, so the same handlers can serve interactions over HTTP
  ([#69](https://github.com/FabrizioCoder/Atreus/issues/69)) without changes.
- The wss/TLS mitigation is the one chosen by the spike; see **Mitigation**.

### Mitigation
Pending the end of the 24-hour soak (started 2026-12-09 16:00 UTC). This section is filled in
with the measurements and the choice before this ADR is merged.

### Trigger to switch to the HTTP fallback
Switch interactions to HTTP (#69) and keep the gateway only for events if, in production or in
a soak, **any** of these happens with the chosen mitigation in place:

- a process crash attributable to the gateway connection more than once in 7 days, or
- more than 1% of interactions in a day unanswered because their shard was reconnecting, or
- a shard that cannot stay connected for 1 hour at a time.

## Alternatives considered
- **HTTP interactions only**: no websocket and no TLS race, but no gateway events: rank-role sync,
  guild join/leave handling and channel validation would need polling. Kept as the fallback.
- **One process per shard**: limits the race to one connection per process but does not remove
  it; it multiplies processes and memory. Evaluated in the spike.
- **Patch `net.websocket`/`net.ssl` upstream**: the right long-term fix (non-blocking TLS with a
  lock), but outside this project's control and timeline.

## Consequences
- The bot gets every gateway event it needs and scales by adding processes with shard ranges.
- Gateway sessions are stored in Redis ([#9](https://github.com/FabrizioCoder/Atreus/issues/9))
  so restarts resume instead of re-identifying.
- Until the TLS issue is fixed upstream, the mitigation is part of the deployment and must be
  kept in the Docker and compose files.
