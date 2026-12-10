# Launch checklist

**Status: checklist for the product owner ([#68](https://github.com/FabrizioCoder/Atreus/issues/68)).**
Atreus gets no public invite link until every box in **Before the public invite** is ticked.
The steps that need the Riot or Discord accounts can only be done by their owner. Never paste the
API key into an issue, a pull request or a chat ([security.md](security.md#leaked-secrets)).

## Riot registration: from Luxanna to Atreus

The approved production key (App ID 527779) is registered to the product **Luxanna**. Riot ties
each key to one product, so that product has to describe Atreus.

1. In the [Developer Portal](https://developer.riotgames.com/), open the product of App ID
   527779. Do not create a new product: a new one would get a new key that needs approval again.
2. Update the fields with the draft below. If the portal does not let you rename the product,
   ask through [Riot's developer support](https://support-developer.riotgames.com/) and say it is
   the same product under a new name.
3. Attach or link the cards from the pull request previews (`pr-previews` branch), and the Lane
   Check card for the feature waiting for approval ([riot-policy.md](riot-policy.md)).
4. Keep Riot's answer: who confirmed it, when, and what was approved or excluded. Record it in
   #68 without the key.
5. Confirm the key still works afterwards: `make riot-contract`, or `/status` in the test server.

**Draft for the registration**

- **Name:** Atreus
- **Product URL:** the site from [#67](https://github.com/FabrizioCoder/Atreus/issues/67)
  (`ATREUS_WEBSITE`). Until it is live, use the repository: https://github.com/FabrizioCoder/Atreus
- **Description:**

  > Atreus is a free Discord bot for League of Legends communities. Players look up public
  > profiles, ranks, match history and mastery by Riot ID, and get them as image cards in
  > English or Spanish. Servers can follow their members' ranked games and receive match and
  > rank-up alerts, a weekly recap and a server leaderboard built from official ranks. Atreus
  > also publishes aggregate champion statistics (tier list, builds, counters), computed from
  > ranked matches it reads through the API at a fixed share of its rate limits; these store no
  > Riot IDs. It shows no information during champion select, no timers or cooldowns, and no
  > win predictions, and it has no betting or paid features. A planned opt-in feature, Lane
  > Check, would DM a player the lane matchup's aggregate stats once their game has loaded; it
  > stays disabled until Riot approves it.

- **Rate limits used:** commands first; tracking up to 70% and the statistics crawler up to 40%
  of each window ([riot.md](riot.md), [stats.md](stats.md)).

## Before the public invite

- [ ] Riot confirmed the registration under the name Atreus (steps above), and the key still works.
- [ ] The policy review is done and the owner agrees with it ([riot-policy.md](riot-policy.md), #66).
- [ ] The site is live with landing page, commands, privacy policy, terms and the legal
      boilerplate (#67). `ATREUS_WEBSITE` points to it, so `/about` links it.
- [ ] Discord application: name, icon, description, and the privacy policy and terms URLs in
      the Developer Portal. The Message Content intent stays off ([configuration.md](configuration.md#intents)).
- [ ] The invite asks only for the permissions in [configuration.md](configuration.md#permissions).
- [ ] Production runs the release being launched: `/readyz` is 200 on both processes, and the
      dashboard shows shards ready ([operations.md](operations.md)).
- [ ] Backups run every day and a restore drill has passed on production ([operations.md](operations.md#restore-drill)).
- [ ] The SLOs are met in the nightly run ([performance.md](performance.md)).
- [ ] The abuse controls are set: `GUILD_COMMANDS_PER_MINUTE`, and `COOLDOWN_SCALE` if needed ([security.md](security.md#threat-model)).
- [ ] `LANE_CHECK` is off unless Riot approved it. `STATS_CRAWL` is on only if the disk budget fits ([stats.md](stats.md)).
- [ ] [SECURITY.md](../SECURITY.md) has a reachable contact for vulnerability reports.

## After launch

- Watch the dashboard and the alerts in [operations.md](operations.md#observability) for the first week.
- Answer Riot's audit questions quickly. Any new feature goes through the product page first.
- Rotate the Riot key if it is ever exposed ([security.md](security.md#rotating-the-riot-api-key)).
