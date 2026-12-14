# Tracking

Back to the [architecture overview](architecture.md).

Tracking ([#42](https://github.com/FabrizioCoder/Atreus/issues/42)) follows Riot accounts for
the guilds that asked for it. Match alerts, rank announcements, leaderboards and recaps are built
on top of it. It runs in the worker (`tracking/engine.v`).

## One registry, many subscriptions

`tracked_accounts` holds each followed account once. `subscriptions` says which guild channels
follow it. An account followed by twenty servers is polled once, like an account followed by
one. Each event fans out to every subscription afterwards.

`store.Tracking` adds an account with its first subscription and removes it with its last one.
Deleting a user's data removes their tracked accounts and subscriptions
([privacy.md](privacy.md)).

## Polling tiers

Each account is in one tier. The tier sets which calls a check makes and when the next check is
due:

| Tier | When | A check calls | Next check |
|---|---|---|---|
| `in_game` | The spectator API sees a game | spectator-v5 | 3 min |
| `ended` | The game ended and its match is not listed yet | match-v5 IDs | 1 min, for up to 20 min |
| `active` | A game in the last 3 hours | spectator-v5 | 4 min |
| `dormant` | No game for longer | match-v5 IDs and spectator-v5 | idle time / 48, from 15 min to 6 h |

The first check of a new account reads its newest match ID as the baseline, so games played
before tracking started are never announced. It also records the account's ranked standings,
so the first game tracked already shows its LP change.

A dormant check makes two calls:

- **Match IDs** find a game that ended since the last check.
- **The spectator API** finds a game in progress. Without it, a check that falls inside the
  first game of a session would wait a whole dormant interval while the session goes on.

An account idle for a few hours is checked every 15 minutes, so a check falls inside any game.
An account idle for weeks is checked every 6 hours, about a third of a call per hour.

Every next check gets up to 20% of jitter. Accounts that changed tier at the same moment would
otherwise stay in step and call Riot in bursts.

While an account is `in_game`, the registry keeps what the spectator API said: the game, its
queue, its start and the champion. The live panel reads it from there
([commands.md](commands.md#live-panel)), without calling Riot.

## Claiming accounts

`next_check_at` is also the lease. A worker claims up to `TRACKING_BATCH` due accounts with
`FOR UPDATE SKIP LOCKED` and moves their `next_check_at` 5 minutes ahead. Then no other worker
polls them, and a worker that dies mid-check only delays them. After the check the worker saves
the real next check. A failed check keeps the account's state and tries again 2 minutes later.

## Matches are fetched once

A new match ID becomes a `track.match` job keyed by the match ID ([the job
queue](architecture.md#the-job-queue)). When several tracked players are in the same game, each
of them finds the same ID and queues the same job, and the key keeps only the first. The match
is fetched once. The response cache and request coalescing ([riot.md](riot.md)) cover the same
match for commands.

The job runs 30 seconds after the match is found, so Riot has updated the ranks. Then, for each
tracked player in the match, it:

1. reads the player's ranked standing (ranked queues only) and records it as an LP snapshot;
2. takes the standing before the game from the last snapshot taken before the game ended. A
   retried job gets the same "before" as the first run;
3. stores the match and the tracked players' rows in `matches` and `match_participants`
   (remakes are skipped), for the live panel and the recaps;
4. queues one `notify.match` job per subscribed guild channel. The job's key is guild, channel,
   match and player, so each guild hears about each game once. Its payload is a
   `tracking.Notice`.

When a guild follows two or more of the match's players, it also queues one `notify.moment` job
for that guild, keyed by guild and match, for the server's moments
([commands.md](commands.md#server-moments)). Remakes have none.

Posting notices is the alerts channel's job
([#43](https://github.com/FabrizioCoder/Atreus/issues/43), [commands.md](commands.md#tracking-and-match-alerts)).

### Alert latency

The target from a game's end to its alert in the channel:

- **95% within 6 minutes for a player the engine knows is active.** That is a game in the last 3
  hours.
- **Within the dormant interval for a player coming back.** That is 15 minutes to 6 hours,
  depending on how long they were idle.

The time adds up from:

- the last in-game check (up to 3 minutes);
- Riot listing the match (about 1 to 2 minutes);
- the `ended` checks every minute;
- the 30-second delay before the match job;
- the post.

The simulation measures the part up to the match being fetched. The worker's
`job_seconds{kind="notify.match"}` histogram measures the post.

## Budget

Tracking calls go through a client of the `tracking` class
([riot.md](riot.md#priority-classes)). They can use 70% of a rate-limit window and always leave
30% to commands. `EngineOptions.slowdown` stretches every interval; the budget guard
([#52](https://github.com/FabrizioCoder/Atreus/issues/52)) raises it when tracking runs out of
room.

## Quotas and the budget guard

[#52](https://github.com/FabrizioCoder/Atreus/issues/52) keeps tracking from taking the
budget every server shares. It works at two levels.

### Per-server quota

A server follows at most `TRACKING_QUOTA` accounts (25 by default). The quota counts accounts,
not channels, so following a player in one more channel needs no room. Past the quota, `/track`
refuses with the quota and how to make room. `/track` alone shows "N of 25".

Two admins adding at the same instant can go one over. The quota is a fairness limit, not a
safety one: the guard below protects the budget.

### Budget guard

The `tracking` class may fill 70% of each window. Past that, its calls wait for a slot and
then fail. `tracking.Guard` keeps tracking under that line by spacing the checks out.

Every 10 seconds the worker reads `Limiter.usage` for every routing value, which says how full
the fullest application window is. That usage becomes a stretch of the polling intervals:

| Usage | Stretch |
|---|---|
| Up to 50% | 1× (the policy as written) |
| 50% to 65% | Grows in a straight line from 1× to 8× |
| 65% or more | 8× |

The stretch:

- **rises at once and falls gradually** (×0.8 per update), so a quiet moment does not bring the
  burst back;
- **is per routing value:** an account is slowed by the most of its platform and its region. A
  busy `americas` slows la1, la2, na1 and br1 accounts and leaves kr's alone.

Nothing fails. Checks and alerts come later, and commands keep their 30%.

`test_simulated_budget_guard` runs 500 accounts against a budget of 12 calls per 10 seconds
per routing value, without and with the guard:

| | Without guard | With guard |
|---|---:|---:|
| Platform calls per hour | 1,206 | 747 |
| 10 s windows over the 70% ceiling (8,640 per routing value, platform and region added) | 889 | 88 |
| Games announced | all | all |
| Fetched within (p95, active players) | 4.75 min | 46 min |

### Simulation: 1000 accounts

`tracking.simulate` runs the real engine against a scripted Riot with a simulated clock. It runs
one day of warm-up, then measures two days. `test_simulated_budget_per_1000_accounts` runs it in
CI and prints this table.

The simulated population:

- **10% grinders:** two sessions of four games a day, in duos, so their matches are shared;
- **25% regulars:** three games on 60% of evenings;
- **25% casuals:** two games on a quarter of days;
- **40% idle:** last played one to eight weeks ago.

Each account is followed by two guild channels. All accounts are on one platform (la1). Platform
calls (spectator-v5, league-v4) count against that platform's routing value. Match-v5 calls count
against its region (americas), which the region's other platforms share.

| | Platform (spectator, league-v4) | Region (match-v5) |
|---|---:|---:|
| Calls per hour | 2274 | 1216 |
| Average per 10 s | 6.32 | 3.38 |
| Busiest 10 s | 39 | 17 |

By endpoint, over the two days:

| Endpoint | Calls | Per hour |
|---|---:|---:|
| spectator-v5 | 106,438 | 2,217 |
| match-v5 IDs | 56,454 | 1,176 |
| league-v4 | 2,727 | 57 |
| match-v5 match | 1,927 | 40 |

- **Fetched once:** every one of the 2,908 games was found, no match was fetched twice, and each
  of the 8,216 expected notices was queued once.
- **Idle accounts:** 0.31 calls an hour each.
- **Latency:**
  - For players the engine knows are active, a match is fetched 3 minutes after the game ends
    (median), and within 4.75 minutes for 95% of games.
  - A player coming back from dormancy waits for the next dormant check: 33.5 minutes for 95%
    of those games. After the first game found, the player is active again.

A production key allows 500 calls every 10 s per routing value, and tracking may use 70% of
that. At this population's average rate, one routing value could carry tens of thousands of
tracked accounts. The busiest 10 seconds, not the average, decide when the guard has to slow
tracking down.
