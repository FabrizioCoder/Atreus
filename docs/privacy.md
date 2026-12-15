# Privacy

Atreus stores as little as it can about people, keeps it for a set time, and deletes all of it
when a user asks ([#28](https://github.com/FabrizioCoder/Atreus/issues/28)). `/privacy` shows
users the same summary.

## What is stored

| Data | Where | Kept |
|---|---|---|
| Discord user ID, chosen language (`/language`), head-to-head consent and being suggested by `/duo` (`/privacy`, both off by default), Lane Check (`/lanecheck`, off by default) and the last game it was sent for | `users` | Until the user deletes it |
| Linked Riot accounts: PUUID, region, Riot ID, primary flag | `riot_accounts` | Until `/unlink` or deletion |
| Open `/link` challenge | `link_challenges` | 20 minutes; the retention job removes expired ones |
| Server language, default region, feed channel | `guild_settings` | While the server uses Atreus |
| LP snapshots of tracked accounts | `lp_snapshots` | 400 days |
| Match statistics of tracked players: the match, and each tracked player's champion, role, result, KDA, CS, gold, damage and vision (not the other players) | `matches`, `match_participants` | 365 days after the game |
| Background jobs | `jobs` | 7 days after they finish |
| Server alert feeds (`/alerts`): channel, region, language, who set it up | `channel_feeds` | Until turned off or the server removes Atreus |
| Tracked accounts (`/track`): PUUID, region, Riot ID, polling state, the game they are in (champion, queue, start); which channels follow them and who set it up | `tracked_accounts`, `subscriptions` | Until no channel follows the account, or its linked owner deletes their data |
| What each feed posted: item and message ID | `feed_posts` | 90 days |
| Rank roles setup (`/rankroles`): queue, lowest tier, the role IDs Atreus created, who set it up | `rank_roles` | Until turned off or the server removes Atreus |
| Statistics crawler: seeds (PUUID, region, tier, when to read them again) and crawled ranked games (champions, roles, results, items, runes, skills; no Riot IDs) | `stat_seeds`, `stat_matches`, `stat_players` | Seeds until 28 days after the ladder pages the crawler reads last showed them (checked once a day per region the crawler reads); games while their patch is one of the two newest ([stats.md](stats.md)) |
| Database backups: full dumps of everything above | Files on the host ([operations.md](operations.md#backups)) | 14 days |
| Riot API answers (public game data) | Redis | Their cache time ([riot.md](riot.md#endpoints-and-cache-times)), 1 day at most |
| A user's language, a guild's settings | Redis | 10 minutes and 60 seconds |
| A server's name, for `/leaderboard` | Redis | 6 hours |

**Head-to-head consent** covers everything that puts two people side by side: the record in
`/compare`, server moments and the pair of the week in the weekly recap. Both people must have
turned it on, and the server must follow both for the last two. It is read each time, so turning
it off takes the person out of every later answer and post. Messages already posted stay in their
channel.

Atreus never asks for passwords: `/link` proves ownership with a profile icon. It does not read
messages or store Discord profile data.

**Appearing in `/duo`** is a separate choice. It lets `/duo` suggest the person to other members of
a server that follows their account, with their rank, main role, most played champion, when they
last played and the record of both together. It is read each time, as head-to-head is.

The website has no cookies, analytics or scripts. Vercel hosts it and handles the IP address and
the request of each visit ([operations.md](operations.md#the-website)).

## Deleting a user's data

`/privacy` → **Delete my data** → confirm. `App.forget_user` then, in one transaction:

1. deletes LP snapshots, match participations and tracking of every account the user linked
   (tracking subscriptions go with it);
2. keeps feeds the user set up in a server (tracking and `/alerts`), with their ID replaced by `0`;
3. deletes the accounts, the open challenge and the user row;

and afterwards drops from Redis the user's cached language, their pending `/link`, and the Riot
answers about their accounts that can be named (account, summoner, ranks, mastery score, live
game). Mastery lists and matches, shared with other players, expire with their cache time.

`/unlink` removes one account and its cached answers; its history stays until the user deletes
their data or it expires.

## Retention job

The worker runs `store.apply_retention` at start and every hour, and counts what it deletes in
`retention_deleted_total`. The periods are constants in `store/retention.v`; changing one
means updating this page and the `/privacy` text.
