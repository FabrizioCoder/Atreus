# The Riot client

Every call to the Riot API goes through `riot.Client`. One call takes these steps:

1. Response cache. A hit answers at once.
2. In-process coalescing. Identical calls that are already in flight wait for the first one.
3. Cross-process coalescing. A short Redis lock lets one process call while the others watch
   the cache.
4. Circuit breaker for the routing value. When it is open, the call fails at once.
5. Rate limit slot, shared by every process through Redis.
6. The HTTP call. Retries and 429 pauses happen here. Answers are asked for compressed (gzip): a
   match with its timeline is about 770 KB, and 60 KB on the wire.

Riot client code lives in [`riot/`](../riot). Static data from Data Dragon lives in
[`staticdata/`](../staticdata), and [static data](#static-data) explains it. Neither one
imports Discord code.

## Routing

Account and match endpoints use regional hosts (`americas`, `europe`, `asia`, `sea`). Every
other endpoint uses the platform host (`la1`, `euw1`, `kr` and so on). `Platform.region()`
maps each platform to its region. Match IDs carry their platform (`KR_7412…`), so
`match_by_id` routes from the ID and not from the caller's region.

## Errors

The kind of error comes from the status code only; error bodies are never read
([#16](https://github.com/FabrizioCoder/Atreus/issues/16)).

| Status | `ErrorKind` | Retried |
|---|---|---|
| 400 | `bad_request` | no |
| 401 | `unauthorized` | no, logged as a key problem |
| 403 | `forbidden` | no, logged as a key problem |
| 404 | `not_found` | no, cached briefly (see below) |
| 429 | `rate_limited` | after `Retry-After`, within the attempt budget |
| 500, 502, 503, 504 | `unavailable` | yes, for idempotent calls |
| network error, timeout | `unavailable` | yes, for idempotent calls |

Models decode with `json2`. A missing field reads as zero, since Riot leaves out zero values.

## Endpoints and cache times

| Method | Path | 200 kept | 404 kept |
|---|---|---|---|
| account-v1.by-riot-id | `/riot/account/v1/accounts/by-riot-id/{gameName}/{tagLine}` | 1 h | 2 min |
| account-v1.by-puuid | `/riot/account/v1/accounts/by-puuid/{puuid}` | 1 h | 2 min |
| summoner-v4.by-puuid | `/lol/summoner/v4/summoners/by-puuid/{puuid}` | 10 min | 2 min |
| league-v4.entries-by-puuid | `/lol/league/v4/entries/by-puuid/{puuid}` | 2 min | 2 min |
| champion-mastery-v4.all | `/lol/champion-mastery/v4/champion-masteries/by-puuid/{puuid}` | 30 min | 5 min |
| champion-mastery-v4.top | `/lol/champion-mastery/v4/champion-masteries/by-puuid/{puuid}/top` | 30 min | 5 min |
| champion-mastery-v4.by-champion | `…/by-puuid/{puuid}/by-champion/{championId}` | 30 min | 5 min |
| champion-mastery-v4.score | `/lol/champion-mastery/v4/scores/by-puuid/{puuid}` | 30 min | 5 min |
| match-v5.ids | `/lol/match/v5/matches/by-puuid/{puuid}/ids` | 1 min | 1 min |
| match-v5.match | `/lol/match/v5/matches/{matchId}` | 24 h | 10 min |
| match-v5.timeline | `/lol/match/v5/matches/{matchId}/timeline` | 6 h | 10 min |
| spectator-v5.active-game | `/lol/spectator/v5/active-games/by-summoner/{puuid}` | 30 s | 30 s |
| champion-v3.rotation | `/lol/platform/v3/champion-rotations` | 6 h | 1 min |
| lol-status-v4.platform | `/lol/status/v4/platform-data` | 2 min | 1 min |
| league-v4.entries | `/lol/league/v4/entries/{queue}/{tier}/{division}` | 30 min | 1 min |
| league-v4.challenger, .grandmaster, .master | `/lol/league/v4/{challenger,grandmaster,master}leagues/by-queue/{queue}` | 30 min | 1 min |

The reasoning behind these times:

- A finished match never changes, so it stays for a day. The 24 h limit only bounds Redis
  memory.
- Rank changes after every game. Two minutes is about the shortest time a player could finish
  another game and look again.
- Match ID lists and the live game change the most, so they are kept briefly. They still keep
  one busy channel from spending the whole budget.
- A 404 is cached as a single NUL byte. Typos in Riot IDs are common, and each lookup costs
  two calls (account, then summoner).

Cache keys are `atreus:riot:c:<routing>:<path with query>`. Metrics:
`riot_cache_total{method,result=hit|miss|coalesced}`,
`riot_requests_total{region,method,status}` and `riot_request_seconds{method}`.

Some commands only read the cache (`Client.cached_match_ids`, `Client.cached_match`): they use
answers another command already paid for and never call Riot. `/live` (#33) works this way for
the other players' recent games. Each game costs one spectator call, plus at most 10
`league-v4` calls on ranked Summoner's Rift (one per player, cached 2 min). Other modes make no
league calls.

The rotation endpoint returns `{"sr":[...],"newplayer":[...]}` (checked 2026-12). The older
`freeChampionIds` fields are gone; `Rotation.free_ids()` and `Rotation.new_players()` read both
shapes.

## Rate limits

Riot sets limits per key, per routing value, and per method. The key has application limits,
and each method has its own limits. Every call takes a slot from both before it goes out
([#17](https://github.com/FabrizioCoder/Atreus/issues/17)).

| Variable | Default | Meaning |
|---|---|---|
| `RIOT_RATE_LIMIT_SHORT` | `500/10s` | Short application limit per routing value (`count/window`, or Riot's `count:seconds`) |
| `RIOT_RATE_LIMIT_LONG` | `30000/10m` | Long application limit per routing value |
| `RIOT_MAX_WAIT` | `10s` | Longest a call waits for a slot; after that it fails as `rate_limited` |

Method limits are not configured. The client learns them from `X-Method-Rate-Limit` on the
first response and stores them in Redis for the other processes. The application limits Riot
reports in `X-App-Rate-Limit` replace the configured ones the same way, per routing value. Development keys allow
`20/1s` and `100/2m`; set the two variables to those when you use one.

The limiter is a sliding window kept in Redis: one sorted set per routing value, limit and
method. A Lua script checks every window and records the call atomically, using Redis `TIME`.
Processes with skewed clocks therefore still share one view of the windows. The tests run
several limiters against one Redis and check that no window ever goes over.

### Priority classes

Every client has a class ([#60](https://github.com/FabrizioCoder/Atreus/issues/60)). The bot's
commands are `interactive`. The worker makes `tracking` and `crawler` clients over the same
limiter with `Client.with_class`.

All classes share the same windows, but each fills them only up to its ceiling:

| Class | Ceiling of every window | So |
|---|---|---|
| `interactive` | 100% | Commands can always use the 30% the others leave |
| `tracking` | 70% | Tracking keeps 30% free for commands |
| `crawler` | 40% | The crawler only runs while tracking leaves room; once tracking holds more than 40% of a window, the crawler gets nothing |

The shares are `riot.Reserve` (30% kept for commands, 30% more for tracking). They apply to
every window: application limits and method limits, on every routing value. The regional
values (`americas`, `europe`, `asia`, `sea`) are budgets of their own, separate from the
platforms, so `match-v5` on `americas` is limited per class like any other.

`Limiter.usage(routing)` says how full the fullest application window is, from 0 to 1. The
tracking budget guard ([#52](https://github.com/FabrizioCoder/Atreus/issues/52)) uses it.
`riot/limiter_test.v` has the load test: four background threads take every slot they can for
two seconds, and commands still get theirs at once.

A 429 response pauses calls for `Retry-After` seconds:

- `X-Rate-Limit-Type: application` pauses the whole routing value.
- `method` and `service` limits pause only that method in that routing value.

Other regions are never paused.

## Retries and the breaker

Idempotent calls are retried up to 3 attempts in total. The wait between attempts is
exponential with full jitter (250 ms base, at most 4 s), so processes that failed together do
not retry together ([#19](https://github.com/FabrizioCoder/Atreus/issues/19)).

Each routing value has its own breaker in Redis, shared by every process:

| State | Calls | Moves to |
|---|---|---|
| Closed | Go through; 5xx and network errors are counted | Open, after 8 failures within 30 s |
| Open | Fail at once with `unavailable` and the time left | Half-open, after 30 s |
| Half-open | Go through | Closed on the first success; open again on a failure |

When Riot is down, commands answer in one of two ways:

- With cached data: the normal card, plus a `Datos de caché · 21:30` footer.
- With nothing cached: the degraded state card (`render.State{kind: .degraded}`). It shows
  the routing value, and the retry time it gives is the time left on the breaker.

## The API key

The key comes from `RIOT_API_KEY`, or from the file `RIOT_API_KEY_FILE` names
([#22](https://github.com/FabrizioCoder/Atreus/issues/22)). `riot.client_from_env` reads it
through `config.RotatingSecret` on every call and rereads the file every 30 s. A rotation
therefore needs no restart, and each process logs `riot key rotated` when it picks up the
new key. [security.md](security.md#rotating-the-riot-api-key) has the procedure and what to do
if a key leaks.

The key never appears in logs. Error text goes through `config.redact`, and the
`X-Riot-Token` header is never logged.

## Static data

`staticdata.Syncer` downloads a patch from Data Dragon when `versions.json` lists a new one
([#20](https://github.com/FabrizioCoder/Atreus/issues/20)):

- data in `es_MX` and `en_US`: champions, items, runes, summoner spells;
- `queues.json`;
- champion squares, item, spell and rune icons, and stat shards.

The worker checks every hour, and the bot syncs once at start when the store is empty.
Images are fetched by 8 workers at a time. A full patch (1,329 images, about 49 MB with the
splash art) took 31 s on 2026-12-09; later syncs only fetch `versions.json`.

Everything lands in `<STATIC_DIR>/<patch>.tmp` first (default `data/static`), and the directory is renamed when it is
complete. Readers therefore never see half a patch. If an image is missing, the patch is not used and the
next run tries again; the only exceptions are stat shard icons, which Riot renames now and then.
The previous patch stays on disk, and older ones are removed.

| Data | Where | Versioned |
|---|---|---|
| JSON per locale | `<patch>/<locale>/*.json` | yes |
| Queues | `<patch>/queues.json` | yes |
| Squares, items, spells | `<patch>/img/{champion,item,spell}/` | yes |
| Rune and tree icons, stat shards | `<patch>/img/perk-images/…` | yes |
| Splash art | `splash/<Champion>_<skin>.jpg`, as downloaded (1215 × 717, already card size) | no |
| Rank emblems | `emblems/<tier>.png`, cropped to the emblem and stored 600 px square by `render.prepare_image` | no |
| Profile icons | `profileicon/<id>.png`, fetched the first time a card needs one | no |
| Arena augments | `augments/<locale>.json` and the icons next to it (403, 1 MB) | no, refreshed daily |
| Patch notes | `notes/<patch>/<locale>.json`, kept after the patch's data is pruned | per patch |

### Arena augments

match-v5 gives an augment as a number, and Data Dragon does not know them. The syncer takes the
game client's list, `cherry-augments.json`, from CommunityDragon (`staticdata/augments.v`): names
in both languages, rarity and icon. The file `cdragon/arena/<locale>.json` looks like the obvious
source but lacks the augments Arena shares with ARAM, 13 % of those in the games checked on
2026-12-13.

The list has no patch of its own, so it is fetched again when it is a day old. If CommunityDragon
fails, the copy on disk stays and the other cards are not affected.

### Patch notes

Riot publishes no API for patch notes, so `/patchnotes` (#41) shows what Data Dragon's numbers
say changed between a patch and the one before it (`staticdata/notes.v`): champion base stats,
ability cooldowns, costs and ranges, and item prices and stats. Each change is sorted by who
it helps: lower cooldowns and costs, higher stats and longer ranges are buffs, the opposite are
nerfs, and a champion or item with both is an adjustment. Text-only changes (an ability that
works differently) are not detected; the card links to Riot's notes for those.

The sync computes the notes of each new patch once, fetching `championFull.json`, `item.json`
and `champion.json` of the patch and the one before it into memory. When the store has no
notes yet it backfills the current patch and the two before it (about 16 MB, once); after
that a new patch costs about 8 MB of downloads.

The renderer reads images only from this store and never from the CDN while it draws a card.
Lookups (`Data.champion`, `Data.tree`, `Data.search`, queues by ID) read the stored JSON and work offline.

## Testing without Riot

`riot/fake` is a local HTTP server that answers from fixtures in `riot/fake/fixtures/`
([#21](https://github.com/FabrizioCoder/Atreus/issues/21)). It can inject faults: a status
code for the next N calls on a path, headers such as `Retry-After`, or a delay. The client,
limiter and breaker tests run against it offline in CI.

`tools/riot_record` records the fixtures from the real API and removes personal data:

- PUUIDs, summoner IDs, game names and tags become stable fake values;
- match IDs keep their platform and get a fake number.

`tools/riot_record --check` compares the fixtures' shape with the live API and lists added or
missing fields. Run it before a release or when Riot announces a change.

`tools/riot_watch` compares the endpoints in `riot.endpoints` with the community OpenAPI
schema of the Riot API. The scheduled `riot-contract` workflow runs it every day and opens an
issue when an endpoint we use is deprecated or removed. Riot keeps old versions for about 60
days, so the issue arrives well before production breaks
([#23](https://github.com/FabrizioCoder/Atreus/issues/23)).
