# Spike 0002: API budget and storage for our own statistics

Issue: [#53](https://github.com/FabrizioCoder/Atreus/issues/53). Decision recorded in
[ADR-0004](../adr/0004-own-statistics.md). The pipeline it led to is described in
[stats.md](../stats.md).

Status: done (2026-12-10).

## Question

Riot publishes no win rates, tier lists, builds or counters. Other bots either partner with a
stats site or crawl matches themselves. Can Atreus crawl enough ranked games, within the share of
the API budget that interactive commands and tracking leave, to publish numbers worth reading?
And what does it cost to store them?

## Budget

A production key allows 500 calls per 10 s and 30,000 per 10 min for each routing value. The
10-minute window binds: 50 calls/s, 180,000 calls/hour. The limiter (#60) reserves 30% of every
window for commands and 30% for tracking, so the crawler may use at most 40%, about 72,000
calls/hour on each region (`americas`, `europe`, `asia`, `sea`). match-v5 is routed by region, so
LAN, LAS, NA and BR share one `americas` budget.

One crawled match costs about 2.2 calls: the match, its timeline, and a share of the match-ID
lists (one per seed, 20 IDs each, some already stored).

| Share of a region's budget the crawler uses | Calls/hour | Matches/hour | Matches/day | Matches per 14-day patch |
|---|---|---|---|---|
| 1% (the default pace, 600 matches/h per platform) | 1,320 | 600 | 14,400 | 200k |
| 10% | 18,000 | 8,200 | 196,000 | 2.75M |
| 40% (the ceiling) | 72,000 | 32,700 | 785,000 | 11M |
| Development key (100 per 2 min), 10% | 300 | 136 | 3,300 | 46k |

The ladder is cheap: one page of a division (205 players) per call, 28 divisions and 3 apex
leagues per platform, about 31 calls a day per platform.

A development key is enough to test the pipeline, not to publish numbers.

## Sample sizes

A win rate near 50% measured over n games has a 95% margin of ±1.96·√(0.25/n):

| Margin | Games |
|---|---|
| ±2 points | 2,401 |
| ±3 points | 1,067 |
| ±4 points | 600 |
| ±5 points | 384 |

Tier lists compare champions whose win rates differ by one or two points, so a champion needs
about 1,000 games in a role before it is ranked. A matchup or duo needs fewer, a few hundred,
because the differences that matter there are larger (five points and more).

Each match has two players in every role, so a champion picked by a share `p` of a role's
players collects about 2·p games of that role per match. Matches needed for 1,000 games:

| Pick share in the role | Matches needed |
|---|---|
| 15% (the most played) | 3,300 |
| 5% | 10,000 |
| 1.5% | 33,000 |
| 0.5% (rare picks) | 100,000 |

Matchups multiply two shares: 300 games of a lane matchup take 10k matches for two popular
champions, 60k for 5% × 5%, 667k for 1.5% × 1.5%.

So 150k–200k matches per patch on one platform group rank every champion played by more than
about 0.5% of its role, and show the matchups of the popular ones. Brackets cut the sample:
Emerald and above is about a fifth of ranked games, Master and above about 2%.

## Storage

Measured on PostgreSQL 16 with 5,000 matches saved through `store.PgStats` (the fixture match
with random champions, timelines included):

| Table | Size | Rows |
|---|---|---|
| `stat_matches` | 856 KB | 5,000 |
| `stat_players` | 10.9 MB | 50,000 |
| `stat_champions` | 336 KB | 2,455 |
| `stat_pairs` | 20.2 MB | 141,036 |
| `stat_choices` | 2.8 MB | 15,787 |
| `stat_bans`, `stat_totals`, `stat_seeds` | 112 KB | — |

- **Raw rows**: 2.3 KB per match, indexes included. 150k matches are 350 MB.
- **Aggregates** grow with the champion combinations, not with the matches. Pairs are lane
  opponents and duo partners only (five lanes, six duo roles), so their worst case is about
  950k rows per patch for the three brackets, 140 MB. Real picks are far more concentrated than
  the random ones measured.
- Saving a match took 15 ms (one transaction, eleven rows); 600 matches/hour is under 1% of one
  connection. Aggregating 5,000 matches took 2.5 s and grows linearly, so a full 150k patch
  takes about 75 s, once an hour.

Two patches of raw matches and their aggregates, with the default cap: about 1 GB.

## Recommendation

**Build**, staged and capped:

1. The crawler runs in the worker at a fixed pace per platform (`STATS_MATCHES_PER_HOUR`, 600 by
   default), in the `crawler` class so it only gets the slots commands and tracking leave, and
   it backs off on any rate limit.
2. A cap per patch (`STATS_PATCH_CAP`, 150k by default) bounds storage; two patches are kept.
3. Seeds come from the ladder of every division, so every bracket is sampled; a match counts in
   the bracket of the player it was found through.
4. Numbers are published only above a minimum sample: 1,000 games for a champion in a role, 400
   for a matchup or duo, 200 for a build choice. Below that the command says there are not
   enough games yet.
5. Brackets: all ranks, Emerald and above, Master and above.

Partnering was not pursued: no partner API was available to us, and our own numbers keep the
bot independent. Skipping the feature leaves out the reason most players use stats sites.

Revisit when one platform group needs more than 10% of its region's budget, or storage passes
2 GB.
