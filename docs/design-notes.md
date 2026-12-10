# Design notes: M8 ideas

M8 ([milestone](https://github.com/FabrizioCoder/Atreus/milestone/9)) collects ideas that are not
planned yet. For each one, this page records what would change in the code, the data it needs,
the Riot policy outcome ([riot-policy.md](riot-policy.md)) and the open questions. Each note is
small enough to turn into a plan when the idea is picked up. None of them is built.

## #69 HTTP interactions as a fallback

**Trigger.** [ADR-001](adr/0001-gateway-with-sharding.md#trigger-to-switch-to-the-http-fallback)
says when to switch. The soak ([spike 0001](spikes/0001-wss-tls-stability.md)) measures it.

**What already works.** Commands do not depend on the transport. They run on
`veyfert.CommandContext`, and `veyfert.Client.handle_http(raw, wait)` already answers an
interaction given as its raw JSON: every command test in `commands/` goes through it.

**What would change**

- A small HTTPS endpoint in `edge/` (`POST /interactions`).
  - It verifies Discord's Ed25519 signature (`X-Signature-Ed25519`, `X-Signature-Timestamp`)
    with V's `crypto.ed25519` before anything else, because veyfert does not verify it.
  - It answers PING with PONG and passes everything else to `handle_http`.
  - It sits behind TLS (a reverse proxy) and is the only public port Atreus would have.
- The interactions endpoint URL is set in the Discord Developer Portal. The gateway then stops
  receiving interactions, so the switch is all or nothing per application.
- **What is lost with the gateway:**
  - Guild create and delete events. Guild names for `/leaderboard` would come from REST with a
    longer cache, and leaving servers would need a daily REST sweep that removes their settings.
  - Shard health (`shard_up`, `/health/shards`). Readiness would become the endpoint's own.
  - Voice states (#79 cannot work).
- Nothing changes in commands, the worker, the stores or the Riot client.

**Open questions.** Whether to keep a single gateway shard only for guild events, which halves
the loss. Where TLS ends on the shared host, where no port is published today
([operations.md](operations.md#production)).

## #70 Riot Sign On (RSO) linking

**Policy.** Allowed: RSO requires a production key, and Atreus has one.

**What would change**

- RSO is OAuth 2.0. `/link` would answer with a button to Riot's authorize URL, with a `state`
  that holds a random nonce. The nonce maps, in Redis, to the Discord user (10 minutes).
- A callback endpoint exchanges the code for tokens, reads `account/v1/accounts/me` for the
  PUUID, and links it like a finished icon challenge (`store.Accounts.link`).
- The tokens are not kept after the PUUID is read, so Atreus stores no new secrets per user.
- It needs a public HTTPS callback, the same exposure as #69. The client secret is one more
  `*_FILE` secret ([security.md](security.md)).

**Existing links.** They stay valid: the icon challenge proved ownership too. RSO becomes the
default and the challenge stays as a fallback while RSO is down. A field
`riot_accounts.verified_by` (`icon`, `rso`) records which one proved each link.

## #71 Web pages per server

**Data.** Read-only views of what is stored: the leaderboard (`lp_snapshots`), recent tracked
matches (`matches`) and head-to-head records (#77).

**Privacy.** Off by default. `/settings` gains `web: off | members | public`:

- `members` uses Discord OAuth to check that the visitor is in the server;
- `public` gets an unguessable URL that can be rotated.

A player appears only when linked, and on head-to-head pages only with h2h consent
(`users.h2h`), as `/compare` already requires.

**Shape.** A third process, or a route in the bot's HTTP server, renders HTML with the card
colors from [site/](../site/README.md). The same Riot legal notice goes in the footer. No Riot
calls are made: it reads only the database.

## #72 Match betting with server points

**Decision: blocked by policy.** "Your product cannot feature betting or gambling functionality",
with no exception for points ([riot-policy.md](riot-policy.md)). It will not be built.

## #73 Esports schedule

**Data source first.** Riot's developer API has no esports schedule. The unofficial LoL Esports
API is used by many sites, but its terms are unclear. Building waits until a source with clear
terms is found.

**Scope.** Only the schedule and alerts: `/esports` for the next matches of a league, and an
`/alerts` item for "match starting". Predictions with stakes are betting (#72). Predictions
without stakes need their own review.

## #74 User installs and DMs

**veyfert supports it.** `@[veyfert.Contexts('guild', 'bot_dm', 'private_channel')]` and
`integration_types` (`guild_install`, `user_install`) are in the declarations.

**What would change.** Five commands are marked `Contexts('guild')` today. The other commands
would add `bot_dm` and `private_channel` and `user_install`, after a review of what each one
assumes:

- Player lookups, game data and stats work anywhere.
- Server features (`/track`, `/alerts`, `/settings`, `/leaderboard`, `/rankroles`, `/teams`)
  stay guild-only. In a DM, Discord hides them.
- In a user-installed context, a command runs in a server without the bot, so it has no bot
  permissions there. Answers must not rely on posting outside the interaction: no channel
  messages and no roles.
- `info_of` already treats `guild_id` as optional. The per-server budget (`AbuseGuard`) skips
  interactions with no guild, and the per-user cooldown still applies.

## #75 `/challenges` leaderboards

**Check the key first.** `lol-challenges-v1` must be available to the production key. Run
`tools/riot_record` against it before any work.

**If it is.** Add `/challenges [player]` for the top challenges and their levels, and a server
leaderboard of challenge points from the tracked accounts. These are official data, which the
policy allows. The challenge config is static data, cached like Data Dragon (`staticdata`).

## #76 Teamfight Tactics

**Separate milestone.** TFT has its own API (`tft-summoner`, `tft-league`, `tft-match`), its own
rate limits per method, its own Data Dragon files and its own game policy
([riot-policy.md](riot-policy.md) did not cover it). The Riot client, limiter, cache and renderer
are reused as they are. The commands (`/tft profile`, `/tft history`, `/tft live`) and the card
designs are new. Plan it as its own milestone after a TFT policy review.

## #77 Server rivalries and moments

**No new Riot calls.** Tracking already stores every match of tracked accounts once
(`matches`, `match_participants`).

**What would change**

- After a match job is stored (`tracking.Engine`), find the other tracked participants who
  are linked members of the same guild with h2h consent.
- For each guild with two or more of them, insert one row in `moments(guild_id, match_id, kind,
  ...)` with a primary key on `(guild_id, match_id)`. A re-ingested match is then a no-op, and
  the moment posts once per guild.
- `rivalries(guild_id, a, b, games_together, wins_together, games_against, a_wins_against)`,
  with `a < b`, is updated in the same transaction, guarded by the moment insert. `/compare`
  reads it instead of recomputing.
- Moments post through the feeds (#43) as a new item kind. The weekly recap (#48) picks the
  pair with the most games that week.

**Retention.** Same as matches, 365 days. Deleting a user removes their rows.

## #78 `/duo` partner finder

**Data.** Stored only:

- games together and their win rate, from `match_participants` of tracked accounts;
- main roles, from the last 30 stored games;
- rank, from the latest `lp_snapshots`;
- activity, from the last game date.

**Opt-in.** A new `users.duo_visible` setting, off by default, in `/privacy`. Only members who
turned it on are suggested, and only to their own server.

**Ranking.** Pairs that cannot queue together are filtered out first (Solo/Duo rank
restrictions, applied to the requested queue). Then the score adds:

- games and win rate together, weighted by sample size, like `stats.score`;
- role complement, for example ADC with support or mid with jungle;
- rank closeness;
- recent activity.

Each suggestion shows its reasons, for example "12 games together, 67% · you ADC, they support
· both Emerald".

**Policy.** Allowed: "Looking For Game (LFG) tools".

## #79 Voice channel match threads

**Policy.** Review it with Lane Check ([riot-policy.md](riot-policy.md)): it is about a game in
progress. It is limited to who is playing together and posts nothing about the opponents until
the game ends.

**What would change**

- **Intents.** The `guild_voice_states` intent, which is not privileged. veyfert has
  `VoiceState` events. Keep only `user → channel` per guild in Redis. Measure its memory with
  `tools/cache_memory.sh` before turning it on ([cache.md](cache.md)).
- **Thread.** When tracking sees a game start for a linked member, check whether other linked
  members of the same guild are in the same voice channel and in the same game (the spectator
  answer lists the participants). Open one thread per `(guild, game)`, using a row with that
  key, so several members do not open several threads.
- **Opt-in.** Mention only members who opted in. The feature is off per guild until enabled in
  `/settings` (`voice_threads`).
- **End of game.** When the match job is stored, post the result card (#43) in the thread.
- **Cost.** No extra Riot calls: the live game and the match come from tracking.
