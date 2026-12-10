# Spike 0001: wss/TLS stability under load

Issue: [#7](https://github.com/FabrizioCoder/Atreus/issues/7). Decision recorded in
[ADR-001](../adr/0001-gateway-with-sharding.md#mitigation).

Status: done. The soak ran **13 hours** (2026-12-09 15:59 UTC to 2026-12-10 05:00 UTC) of
the planned 24. Its runner was stopped from outside at 05:00 UTC: all three groups stopped in
the same minute, without an `exit` record (which a crash writes) or an `end` record (which the
deadline writes). The 13 hours already answer the question, so it was not run again.

## Question

V's `net.websocket` reads the TLS connection on one thread while other threads write to it
([vlang/v#31772](https://github.com/vlang/v/issues/31772)). Does that crash or wedge a veyfert
gateway connection in practice? If it does, which mitigation keeps Atreus on the gateway?

## Method

[`tools/soak`](../../tools/soak/main.v) runs a group of shards of the test bot under a
supervisor ([`run.sh`](../../tools/soak/run.sh)). The supervisor records every exit and
restarts the group. The soak logs one JSON line per lifecycle event and a stats line every
minute (events, disconnects, resumes, heartbeat latency, RSS).

**The write race on every shard.** Every shard sends a presence update every 10 s while its
reader thread is blocked in a TLS read. This is the pattern #31772 describes.

**The groups.** All four shards of a `SHARD_TOTAL=4` bot ran on one machine:

| Group | Shards | Connection | Extra load |
|---|---|---|---|
| `multi` | 0–1 in one process | wss, TLS in V | On the guild's shard: a message sent and deleted every 3 s, typing, interactions |
| `single` | 2 alone | wss, TLS in V | None |
| `proxy` | 3 alone | plain ws to a local nginx that terminates TLS ([`nginx.conf`](../../tools/soak/nginx.conf)) | None |

`proxy` is the candidate mitigation: with TLS outside the process, V's TLS layer never sees the
concurrent read and write.

## Results (13 hours)

| Group | Crashes (exits) | Disconnects | Resumed | Re-identifies | Close codes | Median / longest connected | Slowest resume | Heartbeat median / p95 / max | RSS |
|---|---|---|---|---|---|---|---|---|---|
| `multi` | 0 | 19 (2 shards) | 19 | 0 | 4000 ×8, 1006 ×8, 1001 ×3 | 73 min / 3.6 h | 0.39 s | 58 / 70 / 750 ms | 10–14 MB |
| `single` | 0 | 9 | 9 | 0 | 4000 ×6, 1006 ×2, 1001 ×1 | 66 min / 3.8 h | 0.93 s | 56 / 71 / 653 ms | 7–8 MB |
| `proxy` | 0 | 8 | 8 | 0 | 4000 ×4, 1006 ×4 | 81 min / 2.5 h | 0.42 s | 59 / 76 / 1071 ms | 5–8 MB |

The `multi` load also produced 13,314 `MESSAGE_CREATE`, 12,941 `MESSAGE_DELETE`, 4,429
`TYPING_START` and 135 `INTERACTION_CREATE` events, all received. Two load writes failed with
`response does not start with HTTP/`, a REST read that came back empty. That is the REST
client, not the gateway: veyfert's REST retries cover it.

**What the numbers say**

- No crash, no hang and no lost session in any group. Every disconnect was resumable and
  resumed in under one second, with no re-identify.
- The disconnects come from Discord's side:
  - 4000 is "Discord requested a reconnect";
  - 1006 is the peer closing the socket during a frame;
  - 1001 is going away.

  The groups have about the same rate, roughly one per shard every 70–80 minutes, whether or not
  TLS is inside the process. So the write race did not cause any of them.
- Memory stayed flat and small, with no leak over 13 hours.

**A finding about running the soak.** The soak used the test bot's token while the deployed bot
also ran with it. Shard 0 of the soak's four received some real interactions (`/graph lp`, page
buttons), and they went unanswered there. A soak must use its own application, never the token
of a running bot. [`tools/soak/run.sh`](../../tools/soak/run.sh) should get a second bot's token.

## Conclusion

The race in #31772 is real in the code, but it did not show up in 13 hours of continuous
concurrent writes. **No mitigation is needed beyond resuming**, which veyfert and Atreus already
do, with sessions saved in Redis (#9). The TLS-terminating proxy gave no measurable benefit, so
it is not part of the deployment. Production connects with wss directly. The trigger to switch
to HTTP interactions stays in [ADR-001](../adr/0001-gateway-with-sharding.md), and production
metrics (`shard_disconnects_total`, `shard_up`) keep checking it.
