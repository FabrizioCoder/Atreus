# Riot policy review

**Status: draft for the product owner ([#66](https://github.com/FabrizioCoder/Atreus/issues/66)).**
The decisions below are a reading of Riot's published policies, made on 2026-12-10. Riot
decides through its audit of the product in the Developer Portal. Policies change, so read the
pages again before launch and at every audit.

Sources:

- [General policies](https://developer.riotgames.com/policies/general) (last updated 2025-05-29)
- [Game-specific policies](https://developer.riotgames.com/policies/game-specific) (2026-08-21)
- [League of Legends game and API policy](https://developer.riotgames.com/docs/lol)
- Not read yet: the [Terms of Use](https://developer.riotgames.com/terms) and Riot's
  [privacy notice](https://www.riotgames.com/en/privacy-notice). The owner should read both
  before launch, for retention and deletion terms.

## The rules that matter for Atreus

| Rule (quoted) | Where |
|---|---|
| "Your product cannot feature betting or gambling functionality." | General, Monetization; League |
| "Products must not use or incorporate information not present in the game client that would give players a competitive edge", for example "tracking enemy ultimate cooldowns" | League, Game integrity |
| "Products may not provide any game-session-specific information that would be previously unknown to the player." | League, use cases |
| Approved: "Game overlays that provide static data that is available prior to the game", "Aggregate player stats (no specific players)", "Official Ladder Leaderboards", "Looking For Game (LFG) tools" | League, use cases |
| "Products cannot identify or analyze players who are deliberately hidden by the game." | League |
| "Products should not remove game decisions, but may highlight decisions that are important and give multiple choices." | General and League |
| "Products cannot create alternatives for official skill ranking systems such as the ranked ladder. Prohibited alternatives include MMR or ELO calculators." | General and League |
| "Any new features or changes to a product must be audited through the product's page in the Developer Portal." | General |
| "You may only have one product per key." The description and metadata must be "kept up to date". | General; League |
| The legal boilerplate must appear "in a location that is readily visible to players". | General |
| If you charge: register first, keep "a free tier of access", and offer only subscriptions, donations, crowdfunding, tournament entry fees or currencies that cannot be exchanged back into money. | General, Monetization |

## Decision per feature

**Allowed** means within the policies as written. **Gated** means built but off until Riot's
audit says yes. **Blocked** means it will not be built. Under the general rule, every feature
still goes through the audit of the product's page.

| Feature | Decision | Reason |
|---|---|---|
| `/profile`, `/rank`, `/history`, `/match`, `/mastery`, `/lastplayed`, `/compare` | Allowed | Public stats of a Riot ID someone typed. Riot IDs are shown, not summoner names. Custom games come only through RSO, which Atreus does not use, so none are shown |
| `/live` and the live panel | Allowed, note it in the audit | Reads the official spectator endpoint. It shows the players, champions and public ranks the loading screen also shows; no timers, cooldowns or win chances |
| `/tierlist`, `/best`, `/bans`, `/counters`, `/synergies` | Allowed | "Aggregate player stats (no specific players)". The statistics tables store no Riot IDs ([stats.md](stats.md)) |
| `/build` | Allowed | Information, not instructions: the choices that are played most and win most in the aggregates, with their sample sizes. Nothing is applied in the game client, and nothing decides for the player |
| Statistics crawler | Allowed, note it in the audit | Uses the official API ("supported services ... for data ingestion") within its own share of the rate limits. It does not act as a data broker: nothing is sold or passed on |
| `/leaderboard`, `/rankroles`, LP graph | Allowed | Built only from official ranks and LP ("Official Ladder Leaderboards") |
| `/teams` | Allowed; change recommended | Each player shows a number derived from their official rank and LP. It is not a hidden-MMR estimate, but a reviewer could read it as an alternative rating. **Recommendation:** show the rank emblem and the difference in tiers, not a raw score |
| `/scout` | Allowed | Public stats for up to five Riot IDs the user typed. Nobody hidden by the game is revealed: it reads no champion select |
| Tracking, match alerts, feeds, recaps | Allowed | Public data after the games end, in servers that opted in |
| `/ultimatebravery` | Allowed | A random challenge for fun. It adds variety, which the policy encourages |
| `/champion`, `/item`, `/rune`, `/abilities`, `/rotation`, `/status`, `/patchnotes` | Allowed | Static game data and public status |
| **Lane Check** ([#58](https://github.com/FabrizioCoder/Atreus/issues/58)) | **Gated: off by default (`LANE_CHECK=false`)** | It runs once the game has loaded. It sends the lane opponent with their public rank and mastery, plus aggregate matchup stats, runes and items. It has no timers, cooldowns, win chances or in-game tracking, and the player must opt in. The policy approves "static data that is available prior to the game", but it also forbids "game-session-specific information that would be previously unknown to the player". A lane opponent guessed from picks, sent to the player, could be read either way. Atreus turns it on only after Riot's audit approves it by name |
| **Match betting with server points** ([#72](https://github.com/FabrizioCoder/Atreus/issues/72)) | **Blocked** | "Your product cannot feature betting or gambling functionality." The rule has no exception for points that cannot become money |
| Esports schedule ([#73](https://github.com/FabrizioCoder/Atreus/issues/73)) | Schedule allowed if the data source's terms permit; predictions blocked | Predictions with stakes or points are betting under the rule above. Predictions without any stake need their own review once a data source is chosen |
| RSO linking ([#70](https://github.com/FabrizioCoder/Atreus/issues/70)) | Allowed | RSO is for production keys, which Atreus has. It replaces the icon challenge |
| Web pages per server ([#71](https://github.com/FabrizioCoder/Atreus/issues/71)) | Allowed | The same public data. The pages carry the boilerplate |
| User-installable app ([#74](https://github.com/FabrizioCoder/Atreus/issues/74)) | Allowed | The same features, in a different place |
| `/challenges` leaderboards ([#75](https://github.com/FabrizioCoder/Atreus/issues/75)) | Allowed | Official challenge data |
| TFT ([#76](https://github.com/FabrizioCoder/Atreus/issues/76)) | Needs its own review | TFT has its own game policy, which was not part of this review |
| Rivalries and moments ([#77](https://github.com/FabrizioCoder/Atreus/issues/77)) | Allowed | Finished games, only for members who allowed head-to-head |
| `/duo` partner finder ([#78](https://github.com/FabrizioCoder/Atreus/issues/78)) | Allowed | "Looking For Game (LFG) tools"; only members who agreed to be suggested |
| Voice channel match threads ([#79](https://github.com/FabrizioCoder/Atreus/issues/79)) | Review with Lane Check | It is about a game in progress. Showing only who is playing together is likely fine, but anything about the opponents follows Lane Check's decision |
| Monetization (none today) | Not planned | If it comes: register first, keep a free tier, and never charge for betting or for features that give an edge |

## Already in place

- **Boilerplate.** The legal text ships in `/about` (`legal.disclaimer`, in both languages) and
  in the README. The product site must carry it too ([#67](https://github.com/FabrizioCoder/Atreus/issues/67)).
- **Riot IDs** are shown everywhere instead of summoner names.
- **Keys.** One production key serves this one product. It is never in code, issues or logs
  ([security.md](security.md)).
- **Privacy.** `/privacy` shows and deletes what Atreus stores, and retention periods apply
  ([privacy.md](privacy.md)).

## What the owner must do

1. Read the Terms of Use and the privacy notice. Add anything they require to
   [privacy.md](privacy.md).
2. On the product's Developer Portal page, update the registration ([launch.md](launch.md)) so it
   describes the features above, and say explicitly:
   - the statistics crawler and the rate share it uses;
   - `/live`;
   - Lane Check, as a feature waiting for approval, with the card attached
     (`pr-previews/m6/lane-check.png`).
3. Decide on the `/teams` recommendation.
4. Close #72 as blocked by policy, or keep it open as "won't do".
5. Turn on `LANE_CHECK` only if Riot's answer approves it.
