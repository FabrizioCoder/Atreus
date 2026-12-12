# Statistics

Back to the [architecture overview](architecture.md).

Riot publishes no win rates, tier lists or builds, so Atreus counts them from ranked games it
crawls itself ([ADR-0004](adr/0004-own-statistics.md), sized in
[spikes/0002](spikes/0002-stats-pipeline.md)). The pipeline has four parts:

| Part | Where | What it does |
|---|---|---|
| Crawler | `crawl/`, in the worker | Reads the ladder for seeds and their ranked games, stores each match once |
| Ingestion | `stats/ingest.v` | Turns a match and its timeline into the rows kept: one per player |
| Aggregates | `store/stats.v` | Rebuilds per-patch counts every hour; keeps two patches |
| Read models | `stats/tierlist.v` | Tiers, minimum samples, best choices, matchups |

The commands read the aggregates only: no Riot calls ([commands.md](commands.md#statistics)).

## Crawler

`crawl.Crawler` runs in the worker when `STATS_CRAWL` is on, one thread per platform in
`STATS_PLATFORMS` ([configuration.md](configuration.md)).

- **Seeds.** Once a day it reads the first page of every division from Iron IV to Diamond I and
  the three apex leagues (`league-v4`): about 31 calls per platform. A seed's tier is the
  bracket of the games found through it. When every page was read, the platform's seeds that no read
  has shown for 28 days are deleted.
- **Steps.** Each step claims the next due seed (`store.Stats.due_seeds`: two crawlers never
  read the same player at once), lists its ranked Solo/Duo games since the last one read (a
  week back for a new seed), drops the IDs already stored (`unknown`) and fetches the rest with
  their timelines. A seed is read again after 12 hours.
- **Fetching.** A seed's new matches are fetched four at a time, each with its timeline, and
  stored in order.
- **Pace.** After each step it waits `3600 / STATS_MATCHES_PER_HOUR` seconds for every match
  it fetched, less the time the step took, so `STATS_MATCHES_PER_HOUR` is the pace it keeps
  however slowly Riot answers (a minute when nothing was due).
- **Budget.** Every call goes through `Client.with_class(.crawler)`, which may fill 40% of each
  rate limit window at most, after the slots kept for commands and tracking
  ([riot.md](riot.md)). When no slot comes in time (`riot.is_rate_limited`), the step stops,
  the seed is due again after a minute from where it was, and the crawler waits a minute
  (`crawl_yields_total`). The crawler's client never writes the response cache
  (`Client.passing`), so it cannot push out answers commands use.
- **Once per match.** A match ID is the key of `stat_matches`; a match two seeds share is
  fetched by whoever comes first and skipped by the other.
- **Cap.** Once a patch holds `STATS_PATCH_CAP` matches, games of that patch are skipped.

Metrics: `crawl_matches_fetched_total`, `crawl_matches_stored_total`,
`crawl_matches_known_total` and `crawl_yields_total`, per platform.

## What is stored

`stats.stat_game` keeps only ranked Solo/Duo games of 10 minutes or more that were not
remakes, with ten players in known roles:

- **`stat_matches`:** ID, platform, patch (`16.24`), the seed's tier, end time, the banned
  champions, and whether a timeline was read.
- **`stat_players`:** for each player: team, role, champion, result, the lane opponent's
  champion, and their choices as text so they group as they are. Choices:
  - **runes:** `8000:8008,9111,9103,8017|8300:8321,8347`;
  - **shards** and **spells**;
  - **core:** the first three completed items, in order;
  - **start:** what was bought in the first minute;
  - **boots;**
  - **skills:** the first 15 skill points, `QWEQQRQ…`;
  - **priority:** the order the basic skills were maxed, `QEW`.

  The timeline gives the core, start and skills; without one they are empty and not counted.

No Riot IDs or PUUIDs of the crawled players are stored with the games; the seeds table keeps
the PUUID and platform of each seed to read their history.

About 2.3 KB per match; two patches at the default cap are about 1 GB with their aggregates.

## Aggregates

Every hour the worker rebuilds the patches that got new matches, each in one transaction, for
three brackets: every rank, Emerald and above, Master and above.

| Table | Counts |
|---|---|
| `stat_totals` | Matches per patch and bracket, and when they were built |
| `stat_champions` | Games and wins per role and champion |
| `stat_bans` | Bans per champion |
| `stat_pairs` | Games and wins against the lane opponent (`kind` 0) and with a duo partner (`kind` 1: bot and support, jungle with mid and top) |
| `stat_choices` | Games and wins of each choice per role, champion and kind |

`MemoryStats` and `PgStats` implement the same rules; the contract test in `store/pg_test.v`
holds both to a sample counted by hand. Then only the two newest patches are kept, raw and
aggregated.

## Minimum samples

A number is published only above a minimum sample ([#55](https://github.com/FabrizioCoder/Atreus/issues/55)):

| What | Minimum | Margin of a win rate near 50% |
|---|---|---|
| A champion in a role (tier lists, `/build`) | 1,000 games | ±3 points |
| A matchup or duo | 400 games | ±5 points |
| A build choice | 200 games | ±7 points |

Smaller samples are hidden: the tier list counts the champions left out, matchup cards count
the pairs left out, and `/build` answers that there are not enough games yet.

## Which patch is read

Commands read the newest patch with at least 5,000 matches in the bracket asked for, or the one
with the most. A patch has 5,000 matches days before each champion and matchup reaches its
minimum, so the older patch, if it also has 5,000, answers for what the new one lacks:

| Command | Reads the older patch while the new one has |
|---|---|
| `/tierlist`, `/best` | fewer than 10 ranked champions in the role (if neither has 10, the one with more) |
| `/build` | fewer than 1,000 games of the champion in the role |

The card then shows the older patch, and both the card and the text above it say that the new
one has too few games yet. `/bans` and Lane Check always read the first choice.

`/counters`, `/synergies` and the matchups page of `/build` add up the two newest patches with
5,000 matches, and the card names both ("Patches 16.23 + 16.24"). The minimums apply to the sum.
A matchup changes little between two patches, and one patch is too short for many of them: in a
role with many champions, such as top, a popular champion's most common opponent takes about 4% of
its games. The cost is that a champion changed between the two patches shows a mix of before and
after. Tier lists and builds do not add patches, because a patch changes those most. The
summary page of `/build` shows the hardest opponents of its own patch only.

## Tier list

`stats.role_list` ranks the champions of a role with enough games by a score: the win rate
pulled towards 50% by 500 imaginary games, plus 0.1 points per point of pick rate (up to 20%).
Tiers by place: the top 10% are S+ (at least one champion), the next 25% S, the next 35% A, the
rest B. Pick rate is games over matches; ban rate is bans over matches.

## Builds

For `/build`, the rune page and the core path are the ones with the highest win rate among
those with enough games and at least 5% of the champion's games; shards, spells, start, boots
and the skill order are the most played. The alternative page is the next best one with another
keystone or another secondary tree.

## Lane Check

Lane Check ([#58](https://github.com/FabrizioCoder/Atreus/issues/58)) sends a DM with the likely
lane opponent and the matchup when a ranked game (Solo/Duo or Flex) of a user who turned it on
starts. It is off unless `LANE_CHECK=true`: the bot offers `/lanecheck` and the worker polls
only then, which waits for Riot's audit ([riot-policy.md](riot-policy.md)).

- **Opt-in.** `/lanecheck enabled:True` sets `users.lane_check`; it needs a linked account and
  follows the primary one. Deleting the user's data removes it with the user row.
- **Polling.** The worker checks up to `LANE_CHECK_BATCH` users every
  `LANE_CHECK_EVERY_SECONDS`, one spectator call each, in the tracking class of the budget.
  `users.lane_check_game` records the game sent, so a game is sent once, even when the DM fails.
- **Opponent.** A player with Smite is the jungler; otherwise each champion's role is the one
  it is played in most in the aggregates. The opponent is the enemy in the player's role.
- **Riot's rules on in-game information.** The DM only shows what is known before the game:
  the champions picked (as `/live` does), the opponent's public Solo/Duo rank and champion
  mastery, and the aggregates (matchup win rate, runes, spells, first items). No win
  probability, no timers or cooldowns, nothing that follows the game while it is played.
