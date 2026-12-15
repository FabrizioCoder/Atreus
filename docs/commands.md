# Writing commands

How a command answers, fails and speaks the user's language. The code is in `commands/`.

## Answering

- Every message goes through `commands.reply`, `edit`, `followup`, `update` or `post`
  (`commands/safe.v`), which set `allowed_mentions` to ping nobody unless the command names the
  users. `mentions_test.v` fails when code calls `ctx.write`, `edit_response`, `followup` or
  `messages.write` directly (#12).
- A command that calls Riot, the database or anything slower than a cache read uses
  `app.deferred` (#10). It defers at once, so Discord's 3 second limit never applies, runs the
  work on its own thread and edits the deferral with what the work returns:

```v
fn (p Profile) run(mut ctx veyfert.CommandContext) ! {
	id := p.riot_id
	p.app.deferred(mut ctx, 'profile', false, fn [id] (tr i18n.Translator) !veyfert.MessageOptions {
		account := riot_lookup(id)! // may take seconds
		return veyfert.MessageOptions{ content: tr.t('profile.title', { 'name': account.name }) }
	})!
}
```

| After | The user sees | Setting |
|---|---|---|
| 0 s | Discord's "thinking" state | — |
| `soft` | `error.slow`: still working, Riot is slow | `Deadlines.soft`, 8 s |
| `hard` | `error.timeout`, and the work's late result is dropped | `Deadlines.hard`, 30 s |

The work never touches the interaction, so it cannot answer twice or leave it unanswered.
Every outcome counts in `commands_total{command,outcome}` and `command_seconds`.

## Where a command works

Every command declares both, and `test_commands_declare_where_they_work` fails without them
([#74](https://github.com/FabrizioCoder/Atreus/issues/74)):

| Command | `veyfert.Contexts` | `veyfert.Integrations` |
|---|---|---|
| Most commands | `guild, bot_dm, private_channel`: servers, the DM with Atreus, and DMs and groups with other people | `guild_install, user_install` |
| `/settings`, `/track`, `/alerts`, `/leaderboard`, `/duo`, `/rankroles` | `guild` | `guild_install`: they need Atreus in the server |

A user who adds Atreus to their account can run the first kind in any server, also where Atreus
is not a member, and in DMs. So those commands answer only through the interaction: they never
post in a channel or manage roles, and `InteractionInfo.guild_id` may be empty. In a DM there are
no server settings: the language comes from the user and the region from the command or the
user's account.

## Failing

| Error | The user sees |
|---|---|
| `input.InputError` | What to fix, from `input.<problem>` |
| `commands.UserError{key, args}` | That catalog entry |
| Anything else | `error.generic_ref` with a request id; the error itself is only logged |

`commands.install_defaults` replaces veyfert's English answers for bad options, guard denials,
missing permissions and failed commands with these, all private (#11).

## Cooldowns

`commands.cooldown(app, uses, per)` is a guard field like `veyfert.cooldown`, but it counts in
the shared store, so a user who switches shards does not get a fresh allowance. If the store is
down it lets the command run. Guards of our own deny with `commands.deny_key(key, args)` so the
reason is translated.

Before every command, `AbuseGuard` refuses blocked users and servers. It also caps each server
at `GUILD_COMMANDS_PER_MINUTE` commands a minute, all members together. `COOLDOWN_SCALE`
multiplies the uses of every per-user cooldown. These settings are in
[configuration.md](configuration.md), and the reasons behind them in
[security.md](security.md#threat-model).

## Accounts and regions

Commands about a player take an optional `riot_id` and `region` (`commands.Region`) and call
`app.target_of(riot_id, region, info)` ([#26](https://github.com/FabrizioCoder/Atreus/issues/26)):

| Typed | Account used |
|---|---|
| Nothing | The user's primary account; `account.none` when they have none |
| One of the user's linked Riot IDs, no region | That account, in its own region |
| Any other Riot ID | That ID in the region given, else the server's default (`/settings`), else `link.region_needed` |

Users link accounts with `/link` (an icon challenge: they equip a starter icon picked at random
and press **Verify**; the challenge lasts 20 minutes, works once, and Verify reads Riot without
the cache, 6 times a minute at most), list them and pick the primary one with `/accounts`, and
remove them with `/unlink`. A Riot account belongs to one Discord user; a user has 10 at most.

## Player cards

`/profile`, `/rank`, `/history`, `/match`, `/mastery`, `/lastplayed` and `/live` (#29–#34) also take a `user` option: that person's
primary account, or `profile.user_none`. The target is resolved before deferring, so a missing
account is an immediate private answer, and an unknown Riot ID is a text answer, never an
empty card.

Their cards have pages (`app.paged`, `app.page_message`): the message stores the command's
arguments (Riot ID, region, PUUID, and the match ID for `/match`) and each button renders its
page again from them.

| Command | Pages | Riot calls |
|---|---|---|
| `/profile` | Summary, Ranked, Champions | summoner, league entries, top 30 mastery, last 20 match IDs and the matches, live game |
| `/rank` | one, all queues or the one asked for | summoner, league entries |
| `/history` | 3 pages of 7 | last 21 match IDs and the matches, filtered by queue (the Arena filter asks for each Arena queue) |
| `/match` | Summary, Scoreboard, Timeline (Arena: Augments instead of Timeline, and the scoreboard has a block per team; remake: summary only) | match IDs, the match, its timeline |
| `/mastery` | one: top 10 champions, the bar is progress to the next level (#34) | all champion masteries, mastery score |
| `/compare` | Stats, Champions (#39) | one player given, in any option, is compared with the caller, and two with each other; for each player: the last 20 ranked match IDs and the matches, league entries; head-to-head only between two linked players who both turned it on in `/privacy`, adding the games both were in that tracking stored in the last 365 days (#77) |
| `/live` | Teams, Runes and bans (#33); Arena: one list of players | the live game, then each player's league entries (at most 10, Summoner's Rift only); win rates, form and the insight line only from matches already cached |
| `/lastplayed` | one: when a champion was last played, and the last game with it (#34) | the champion's mastery (404 is "never played"), last 20 match IDs and the matches |

LP changes and the LP graph come from the LP snapshots (`store.Snapshots`, #49): a game shows
its LP only when snapshots before and after it exist; otherwise the LP column is hidden rather
than guessed. Riot's league-v4 has no Arena rating, so Arena shows as unranked.

### Arena

`stats.is_arena` recognizes Arena by its game mode (`CHERRY`) or its queue: 1750 and 1740 (six
teams of three), and 1700 and 1710 (the duos of before). Riot's public queue list has only the last
two, so a new queue ID shows up as Arena through the mode; add it to `stats.arena_queues` so the
`/history` filter finds it too.

- A team is `playerSubteamId` (`stats.side_of`). `teamId` only says who finished in the top half.
- The result is the place. Scores leave out vision and farm, which Arena does not have.
- The summary names the player's augments, and the Augments page has everyone's. Riot sends only
  their IDs; names, rarities and icons come from CommunityDragon
  ([riot.md](riot.md#arena-augments)). The tile behind an icon is its rarity: silver, gold or
  prismatic. Riot's policy forbids win rates of Arena augments, so cards show only what was picked.
- The live API lists all 18 players as one team, without saying who plays with whom, so `/live`
  shows one list.

`match` is a V keyword, so its `CommandTexts` field is `match_`
(`@[veyfert.Locale('match_')]`); its catalog keys are still `cmd.match.*`.

## Game data cards

These read Data Dragon from the local store (`staticdata`) and make no Riot calls, except
`/rotation` and `/status`:

| Command | Pages | Data |
|---|---|---|
| `/champion` | Summary, one page per skin, Lore (#35) | `championFull.json`; skin splash art fetched on first view |
| `/abilities` | one; `detail` adds the full text (#35) | `championFull.json` |
| `/item`, `/rune` | one (#36) | `item.json`, `runesReforged.json` |
| `/ultimatebravery` | one; the button rolls again (#40) | items, spells and runes legal on Summoner's Rift |
| `/rotation` | one (#37) | champion-v3 rotation, the card cached for the week |
| `/status` | one; Refresh draws it again (#38) | lol-status-v4 for the region and 6 others, cached 2 minutes |
| `/patchnotes` | one, with a button to Riot's notes (#41) | notes computed by the sync (see [riot.md](riot.md#patch-notes)) |

Champion, item and rune options autocomplete from data in memory, in the user's language and
then in English, so suggestions never wait on the network.

## Channel feeds

`/alerts` (Manage Server) picks one channel per kind of automatic post: `status` (incidents
and maintenance of a region), `patchnotes` (patch day), `rotation` (every Tuesday) and
`leaderboard` (posted at once, then the same message edited every Monday at 09:00 UTC) and
`live` (the live panel, below), `recap` (daily and weekly recaps, below) and `moments` (members
who share a game, below). The channel is
proven with a short notice, as `/settings` does. The worker posts them
([architecture.md](architecture.md)); the bot only stores the choice in `channel_feeds`.

### Live panel

The `live` feed keeps one message per server
([#47](https://github.com/FabrizioCoder/Atreus/issues/47)):

- **Playing now:** who is in a game, longest running first, with the champion, queue and game
  time. A member's linked accounts are one person, named after their primary account; players
  in the same game share a row (`Ana · Beto`, `Flex · duo`). Rows of linked members are
  outlined. Three games fit; the rest are counted (`+2 more games`).
- **Recently:** the games tracked players finished in the last 24 hours, with the rank after
  the game and the LP it moved, from the LP snapshots.
- **Cost:** the panel asks Riot nothing. It reads what tracking stored: the live game of each
  account and the games it handled. A game shows up once tracking sees it (every 3 minutes in
  game, longer while the budget guard stretches polling). The worker checks the panel every
  feed round (2 minutes) and edits the message only when what it shows changed, or after
  half an hour, so the "updated" time shows it is alive.
- A deleted panel message is posted again.

### Recaps

The `recap` feed posts a server's week every Monday from 09:00 UTC (Monday to Sunday, UTC) and
its day at 23:00 UTC ([#48](https://github.com/FabrizioCoder/Atreus/issues/48)):

- **Four awards:** the biggest climber (Solo/Duo LP), the most games, the best KDA (3 games or
  more) and the worst losing streak (2 losses in a row or more). An award nobody earned says so.
- **LP race:** the Solo/Duo LP each person moved, gains right and losses left. A week shows six
  people, a day four; when there are more, the top ones and the two biggest losses.
- **Pair of the week** (weekly only): the two members who faced each other most, twice or more,
  with their record. When nobody did, the two who played most together, three games or more.
  Only members who allow head-to-head appear ([#77](https://github.com/FabrizioCoder/Atreus/issues/77)).
- A member's linked accounts count as one person, their LP and games added up.
- Everything comes from what tracking stored, the games it handled and the LP snapshots; no
  Riot call is made. A period without games or LP changes posts nothing. The week is posted
  only on Monday and the day only until 01:00 UTC, so turning the feed on mid-week posts
  nothing old.

### Server moments

The `moments` feed posts the games that members of the server shared
([#77](https://github.com/FabrizioCoder/Atreus/issues/77)), after their match alerts:

- **Who appears:** members the server follows with `/track`, with a linked account, who turned
  head-to-head on in `/privacy`. A game needs two of them. Anyone else in it is left out, not
  named.
- **On opposing teams:** who beat whom, in which position when they shared it, how many times
  this week (since Monday, UTC) and their head-to-head record.
- **On one team:** whether they won or lost, their record as a team and, from three in a row,
  the streak. *Carried* needs a won duo game without a support in it, at least twice the damage
  and a better KDA, and a KDA under 2 for the other.
- **Three or more members** share one post. With members on both sides, the record is the one of
  the first of each side, and the post says whose.
- **What counts:** games in any queue but those against bots. In Arena, only members of one team.
  Records cover the games tracking stored in the last 365 days, so they start when the server
  follows both players.
- **Once per guild:** `feed_posts` claims the match first, so a match handled twice is posted
  once. Turning the feed on posts nothing old.
- **Cost:** no Riot call is made. The rows come from `matches` and `match_participants`.

## Tracking and match alerts

`/track` (Manage Server) follows a player by Riot ID or linked member. The worker posts each of
their games in the chosen channel, or in the channel where the command ran
([#43](https://github.com/FabrizioCoder/Atreus/issues/43)). The channel is proven with a short
notice. `/track` alone lists who the server follows and how much of its quota that uses; `off`
stops following a player. A server follows at most `TRACKING_QUOTA` accounts (25); past that
`/track` says so and how to make room. How accounts are polled is in [tracking.md](tracking.md).

The alert is the `/match` summary card, with the LP change from the snapshots tracking
records:

- **Scoreboard and Timeline buttons** answer privately, so the shared post never changes. They
  work for 7 days.
- **One alert per player:** two tracked players in the same game get one card each, each drawn
  from that player's side.
- **Once per guild:** a guild gets each game once, even when it follows the player in several
  channels or the job runs twice. `feed_posts` claims it first.
- **A channel that is gone** (deleted, or access lost) stops following the player.

After a ranked game, a change of rank gets its own card in the same channel
([#44](https://github.com/FabrizioCoder/Atreus/issues/44)):

- **What is announced:** a promotion or demotion (a new tier or division), the first rank of the
  season, and, for Master and above, a new best past each hundred LP. A promotion series
  announces nothing until it is won, since only the division counts.
- **The card:** the new tier and its emblem, where the player came from, the last three steps of
  the climb with their dates, and the week's games, all from the LP snapshots. A demotion keeps
  the layout without the glow or coral.
- **Once per guild,** after the game's alert. The announcement is claimed in `feed_posts`
  (`rank`, per player, queue and game), so a restart or a retried job never posts it twice.

## LP graph

`/graph lp` draws a player's LP over time ([#49](https://github.com/FabrizioCoder/Atreus/issues/49)):
the Riot ID typed, the member picked, or the caller's linked account, in Solo/Duo or Flex.

- **Data:** the LP snapshots tracking records whenever a standing changes (after each ranked
  game). Riot keeps no LP history, so a player no server follows with `/track` has none, and
  the card says so. The only Riot call resolves a typed Riot ID. Snapshots are kept 400 days
  ([privacy.md](privacy.md)).
- **Card:** the net LP, the peak and the games in the period; the line over tier bands, on one
  scale where each division is 100 LP, so a promotion reads as crossing a band. The peak is
  coral, now is white, and each tier promotion is marked.
- **Periods:** 30 days, 90 days (the default) and the season, the current year. The menu under
  the card switches between them.

## Scouting

`/scout` reads a team from up to five Riot IDs, for Clash and customs
([#50](https://github.com/FabrizioCoder/Atreus/issues/50)). Repeated IDs count once.

- **Per player:** the Solo/Duo rank and their last 20 ranked games (any game when they have
  no ranked ones): the role they play most, their three most played champions and a tag:
  *One-trick* (60% or more of 8+ games on one champion), *On a streak* (3+ wins in a row) or
  *Aggressive* (8+ kills a game on average).
- **Suggested bans:** up to three, one-tricks first, then a champion on a win streak, then the
  others' mains, the most played first.
- **Calls:** per player one account lookup, one league call, one or two match ID lists and at
  most 20 matches, most of them cached. A player whose lookups fail is drawn as *No data*, and
  the summary counts the incomplete players, also those with some matches missing.

## Custom teams

`/teams` splits ten players into two balanced teams for a custom game
([#51](https://github.com/FabrizioCoder/Atreus/issues/51)). Each player is a member with a
linked account (their primary one) or a Riot ID, optionally followed by the roles they want:
`@Ana mid`, `Sombra Arcana#LAN adc/sup`, `Beto#LAN fill`. Roles: top, jungle (jungla, jg),
mid, adc (bot), support (sup, soporte); fill or none means any.

- **Score:** the Solo/Duo standing on one ladder line (100 points a division, Iron IV at 0,
  Master at 2800) moved by the win rate of the last 10 ranked games, up to ±200 at 100% or 0%,
  less with fewer games. A player without a rank gets the median of the ranked ones.
- **Split:** every split of the ten into two teams of five and every way to give out the roles
  is tried. The best has the smallest score difference in percent plus 3 points for each
  player outside the roles they asked for (a later choice of theirs counts a quarter of that).
  Ties go to a fixed order, so the same players in the same order give the same teams.
- **Why it is fair:** the card shows both totals, the difference (green up to 5%), how many
  got a role they asked for and who did not. The menu under the card shows the next four best
  splits.
- **Calls:** per player one account lookup, one league call, one or two match ID lists and at
  most 10 matches, the same bound as two `/scout` cards, most of them cached.

## Statistics

`/tierlist`, `/best`, `/bans`, `/build`, `/counters` and `/synergies` read Atreus' own
aggregates ([#56](https://github.com/FabrizioCoder/Atreus/issues/56),
[#57](https://github.com/FabrizioCoder/Atreus/issues/57), [stats.md](stats.md)): no Riot calls.
Every card shows the patch, the bracket (`ranks`: every rank, Emerald and above, Master and
above) and the sample size. Right after a patch the previous one may answer, and the card says
so ([which patch is read](stats.md#which-patch-is-read)).

- **`/tierlist`:** one page per role (the role option picks the first), champions in S+, S, A
  and B with their win rates; the footer counts the champions under the minimum.
- **`/best`:** the five strongest champions of a role: tier, win rate, pick rate and games.
- **`/bans`:** the ten most banned champions and their ban rates.
- **`/build`:** three pages for a champion in a role (its main role when left out):
  - **Summary:** tier, win, pick and ban rates, the core path and its win rate, the skill
    order and priority, the three hardest matchups;
  - **Runes:** the page with the best win rate and how often it is used, shards, spells,
    start and boots, and an alternative page;
  - **Matchups:** hard and easy lane opponents and the best duo partners.
- **`/counters`:** the matchups page with the five hardest and five easiest lane opponents, from
  the two newest patches added up.
- **`/synergies`:** the duo partners the champion wins most and least with, from the same two
  patches.

Each suggestion shows its win rate and games. A champion under 1,000 games in the role answers
that there are not enough games yet; matchups under 400 games are left out and counted.

## Lane Check

`/lanecheck enabled:True` turns on a DM when a ranked game of the user's primary account starts
([#58](https://github.com/FabrizioCoder/Atreus/issues/58)): the likely lane opponent with their
rank and mastery, the matchup win rate, and suggested runes, spells and first items. Off by
default, one DM per game, only data from before the game ([stats.md](stats.md#lane-check)).
`/lanecheck enabled:False` turns it off. The command exists only with `LANE_CHECK=true`, which
waits for Riot's audit ([riot-policy.md](riot-policy.md)).

## Leaderboard

`/leaderboard` ranks the players the server tracks with `/track`
([#45](https://github.com/FabrizioCoder/Atreus/issues/45)), from the LP snapshots tracking records.
It takes no Riot calls beyond each shown player's top mastery champion, for the splash and the
square.

- **Queue:** Solo/Duo (default) or Flex.
- **Board:** rank (default); win rate, which needs at least 10 games; or games in the last
  7 days.
- **Movement:** each player's place against their place a week ago, from the snapshots then. A
  player tracked during the week compares with their first snapshot; one with no place a week
  ago shows "new". The games board has no movement, since it starts from zero.
- **Ties** share a place and the next one skips it (1, 2, 2, 4). **Unranked players** and those
  short of games have no place; the subtitle counts them.
- **Pages:** the first has the top three on the podium and places 4 to 8; the next ones have 11
  rows each.
- The **server name** is read from Discord and cached in Redis for 6 hours.

## Duo finder

`/duo` suggests up to five members to play ranked with
([#78](https://github.com/FabrizioCoder/Atreus/issues/78)), best first, with the reasons for each.
Suggestions come only from what tracking stored. Riot is asked one thing, the rank of whoever runs
the command, and only when tracking does not keep it.

- **Who appears:** members the server follows with `/track`, with a linked account, who turned
  *Appear in /duo* on in `/privacy` (off by default, apart from head-to-head).
- **Who can ask:** anyone in the server with a linked account, followed or not; in Solo/Duo it needs
  a rank. Games together and roles still come from tracked games, so for an account no server
  follows the role is unknown, and the order depends on rank and recent activity.
- **Who is left out:** pairs that Riot does not let queue together, accounts on another region and
  people without a game in 30 days. The subtitle counts them without names.
- **Score, out of 100:**
  - 40 for their win rate together on Summoner's Rift in the last 365 days, pulled towards 50%
    with few games. No games together is worth 20;
  - 30 for their main roles in their last 30 games: bot and support 30, jungle with top, mid or
    support 24, other pairs 15, the same role 0;
  - 20 for the LP between them, down to 0 at two tiers;
  - 10 for how recently they played.
- **Several accounts:** the caller's primary account counts, or the first with a rank in the
  queue. Of the other person's accounts, the closest one that can queue.

The pairs allowed come from Riot's support page [Ranked Tiers, Divisions, and
Queues](https://support.riotgames.com/en-us/league-of-legends/gameplay/ranked-tiers-divisions-and-queues)
(2026-05-07), in `stats.can_queue`:

| Solo/Duo | Can queue with |
|---|---|
| Iron, Bronze | Iron to Silver |
| Silver | Iron to Gold |
| Gold | Silver to Platinum |
| Platinum | Gold to Emerald |
| Emerald | Platinum to Diamond III |
| Diamond IV to II | Emerald II to Diamond II |
| Diamond I | Diamond III to Master under 200 LP |
| Master | Diamond I, when under 200 LP, and Master within 400 LP; nobody in Korea |
| Grandmaster, Challenger | Nobody |

Some rows disagree (Diamond I lists Diamond II, which does not list it back), so a pair needs both
rows. In **Flex** everyone up to Diamond can play together, and Master and above from Emerald.
Riot also limits players whose hidden MMR is Master; nobody outside Riot can see it, so `/duo`
cannot either.

## Rank roles

`/rankroles` gives members a role for their rank in one queue
([#46](https://github.com/FabrizioCoder/Atreus/issues/46)).

- **Setting up** (Manage Server): `queue` and `from`, the lowest tier with a role. Atreus creates
  one role per tier from there up, named in the server's language and colored like the tier,
  and deletes the ones below a raised `from`. It needs **Manage Roles**. It refuses when the
  server lacks room under Discord's limit of 250 roles, and says how much room is left.
- **Who gets one:** a member's primary linked account decides their role. Members get it when
  rank roles are set up (every member who owns an account the server tracks; Riot says the rank
  that tracking has not recorded yet), after any of their
  tracked ranked games (the rank-up card then says the role was given), and when they run
  `/rankroles` themselves, which reads their rank from Riot.
- **Changes are minimal:** Atreus reads the member's roles and adds or removes only what
  differs. A member who left, or a role Atreus can no longer manage, is skipped and logged.
- **`off`** deletes the roles Atreus created and forgets the setup.

## Language

The reply language is the user's choice (`/language`), then the server's (`/settings`), then
the language of the user's Discord client, then English (#11). Both choices are cached in Redis:
10 minutes for users, 60 seconds for servers, and replaced at once when they change.

## Text

Names, descriptions, option names and choices come from `cmd.<command>.*` in the catalogs
(`i18n/locales/`); the English text in `@[veyfert.Declare]` must equal the `en` catalog, which
`testing_test.v` checks. The user's language is resolved as described in the
[architecture overview](architecture.md). Formatting rules for the text itself are in
[style.md](style.md).
