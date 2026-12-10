# ADR-0004: Atreus crawls ranked games for its own statistics

## Status
Accepted (2026-12-10).

## Context
Tier lists, builds, counters and ban rates
([#56](https://github.com/FabrizioCoder/Atreus/issues/56),
[#57](https://github.com/FabrizioCoder/Atreus/issues/57)) need win, pick and ban rates that Riot
does not publish. The spike ([#53](https://github.com/FabrizioCoder/Atreus/issues/53),
[spikes/0002](../spikes/0002-stats-pipeline.md)) measured what crawling costs: about 2.2 calls and
2.3 KB per match, and 150k–200k matches per patch to rank every champion played by more than
0.5% of its role.

## Decision
Build the pipeline in Atreus, capped:

- `crawl/` runs in the worker, one thread per platform in `STATS_PLATFORMS`, at
  `STATS_MATCHES_PER_HOUR` per platform, in the `crawler` class of the request budget (40% of
  each window at most, after commands and tracking). It backs off on a rate limit and never
  fills the response cache.
- Seeds are the ladder of every division and the apex leagues, read daily. Only ranked Solo/Duo
  games of 10 minutes or more are kept, once per match ID, with the tier of the seed that found
  them as their bracket.
- `store.Stats` keeps the raw players of at most `STATS_PATCH_CAP` matches per patch and two
  patches; hourly it rebuilds the aggregates of the patches that changed, in one transaction.
- `stats/` publishes a number only above a minimum sample (1,000 games per champion and role,
  400 per matchup or duo, 200 per build choice) and every card shows the patch, the bracket and
  the sample.

## Alternatives considered
- **Partner with a stats site.** No partner API was available, and it would tie features to
  another company's terms and uptime.
- **Skip the feature.** It is the main reason players use stats sites and bots.
- **Store whole match JSON.** About 25 KB per match with the timeline instead of 2.3 KB, for
  fields we do not use; the raw players we keep can rebuild every aggregate.

## Consequences
- Numbers start empty and fill over the first days of a patch. Commands say so instead of
  showing small samples.
- The crawler's pace, the cap and the platforms are operator settings; the storage estimate in
  the spike is the guide (about 1 GB at the defaults).
- Revisit when one platform group needs more than 10% of its region's budget, or storage passes
  2 GB.
