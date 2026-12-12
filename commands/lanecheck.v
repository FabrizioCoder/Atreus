module commands

import i18n
import json2
import obs
import render
import riot
import stats
import store
import veyfert

// Lane Check (#58): a DM with the likely lane opponent and the matchup when a game of a player
// who turned it on starts. It is opt-in (`/lanecheck`), and it only shows what is known before
// the game: the champions picked (spectator-v5, as /live does), the opponent's public rank and
// mastery, and Atreus' aggregates. No win probability, no timers or cooldowns, nothing that
// follows the game once it is played; one DM per game. The worker polls the users who turned it
// on with the tracking share of the request budget.

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'lanecheck', description: 'A DM with your lane matchup when your ranked game starts')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('lanecheck')]
pub struct LaneCheckCommand {
	app &App
mut:
	enabled bool @[veyfert.Desc: 'Turn Lane Check on or off']
}

fn (c LaneCheckCommand) run(mut ctx veyfert.CommandContext) ! {
	info := info_of(ctx)
	tr := c.app.translator(info)
	user := info.user_id.u64()
	mut accounts := c.app.accounts
	if c.enabled && accounts.accounts(user)!.len == 0 {
		reply(mut ctx, content: tr.t('lanecheck.no_account', {}), ephemeral: true)!
		return
	}
	accounts.set_lane_check(user, c.enabled)!
	reply(mut ctx,
		content:   tr.t(if c.enabled { 'lanecheck.on' } else { 'lanecheck.off' }, {})
		ephemeral: true
	)!
}

// DirectMessages sends a card to a user's DMs; DiscordOutbox in production, a fake in tests.
pub interface DirectMessages {
mut:
	dm(user u64, m FeedMessage) !
}

struct DmOpen {
	recipient_id string
}

struct ChannelBrief {
	id string
}

pub fn (mut o DiscordOutbox) dm(user u64, m FeedMessage) ! {
	body := o.client.rest.request(.post, '/users/@me/channels',
		body: json2.encode(DmOpen{
			recipient_id: user.str()
		})
	) or { return outbox_error(err) }
	channel := json2.decode[ChannelBrief](body)!
	o.send(channel.id.u64(), m)!
}

// LaneChecker polls the users with Lane Check on, a batch per round.
@[heap]
pub struct LaneChecker {
mut:
	app   &App
	dms   DirectMessages
	after u64 // where the next round starts
}

pub fn new_lane_checker(app &App, dms DirectMessages) &LaneChecker {
	return &LaneChecker{
		app: app
		dms: dms
	}
}

// lane_queues are the games a Lane Check is sent for: ranked Solo/Duo and Flex.
const lane_queues = [420, 440]

// round checks up to `batch` users and returns how many DMs it sent.
pub fn (mut l LaneChecker) round(batch int) !int {
	mut accounts := l.app.accounts
	users := accounts.lane_checkers(l.after, batch)!
	l.after = if users.len < batch { u64(0) } else { users.last() }
	mut sent := 0
	for u in users {
		ok := l.check(u) or {
			l.app.log.warn('lane check failed', obs.err_fields(err))
			false
		}
		if ok {
			sent++
		}
	}
	return sent
}

fn (mut l LaneChecker) check(user u64) !bool {
	mut accounts := l.app.accounts
	accts := accounts.accounts(user)!
	if accts.len == 0 {
		return false
	}
	acc := accts[0]
	p := region_of(acc.platform) or { return false }
	mut client := l.app.riot_client()!.with_class(.tracking)
	game, playing := client.active_game(p, acc.puuid)!
	if !playing || game.game_queue_config_id !in lane_queues {
		return false
	}
	// Recorded first: a game is sent at most once, even when the DM fails.
	if !accounts.lane_game(user, game.game_id)! {
		return false
	}
	tr := i18n.new(i18n.parse(accounts.locale(user)!) or { i18n.english })
	card, alt := l.app.lane_check_card(p, acc.puuid, game, tr)!
	l.dms.dm(user, FeedMessage{
		card: card
		alt:  alt
	})!
	mut metrics := l.app.metrics
	metrics.inc('lane_checks_sent_total', 'Lane Check DMs sent', {}, 1)
	return true
}

// lane_role guesses a player's role: Smite is the jungle, otherwise the role the champion is
// played in most.
fn lane_role(p riot.CurrentParticipant, champions []store.ChampionStat) string {
	if 11 in [p.spell1_id, p.spell2_id] {
		return 'JUNGLE'
	}
	return stats.played_role(champions, p.champion_id) or { '' }
}

pub fn (a &App) lane_check_card(p riot.Platform, puuid string, game riot.CurrentGame, tr i18n.Translator) !(render.Image, string) {
	mut me := riot.CurrentParticipant{}
	for x in game.participants {
		if x.puuid == puuid {
			me = x
		}
	}
	if me.puuid == '' {
		return error('lane check: the player is not in the game')
	}
	v := a.stat_view(0)!
	look := a.static_look(tr)
	role := lane_role(me, v.champions)
	mut opp := riot.CurrentParticipant{}
	if role != '' {
		for x in game.participants {
			if x.team_id != me.team_id && lane_role(x, v.champions) == role {
				opp = x
				break
			}
		}
	}
	found := opp.puuid != ''
	mine := look.champion_name(me.champion_id, '')
	theirs := if found { look.champion_name(opp.champion_id, '') } else { '' }
	mut line := []string{}
	mut rate := 0.0
	mut rate_games := 0
	mut st := a.statistics
	mut client := a.riot_client()!.with_class(.tracking)
	if found {
		if entries := client.league_entries(p, opp.puuid) {
			for e in entries {
				if e.queue_type == 'RANKED_SOLO_5x5' {
					line << rank_name(e.tier, e.rank, tr)
				}
			}
		}
		if m := client.mastery_champion(p, opp.puuid, opp.champion_id) {
			line << tr.t('lanecheck.mastery', {
				'champion': theirs
				'level':    m.champion_level.str()
				'points':   compact(m.champion_points, tr)
			})
		}
		if v.patch != '' {
			for pr in st.pairs(v.patch, 0, store.pair_vs, role, me.champion_id)! {
				if pr.other == opp.champion_id && pr.games >= stats.min_pair_games {
					rate, rate_games = stats.rate(pr.wins, pr.games), pr.games
				}
			}
		}
	}
	// What the aggregates suggest for the player's champion in the role.
	mut runes := []string{}
	mut items := []string{}
	if v.patch != '' && role != '' {
		choices := st.choices(v.patch, 0, role, me.champion_id)!
		mut games := 0
		for c in v.champions {
			if c.champion == me.champion_id && c.role == role {
				games = c.games
			}
		}
		m := stats.Minimums{}
		if best := stats.best_choice(choices, 'runes', games, m, false) {
			if page := parse_rune_page(best.choice) {
				if page.runes.len > 0 {
					runes << look.rune_file(look.rune_icon_of(page.runes[0]))
				}
			}
		}
		if s := stats.best_choice(choices, 'spells', games, m, true) {
			runes << s.choice.split(',').map(look.spell(it.int()))
		}
		if core := stats.best_choice(choices, 'core', games, m, false) {
			items = core.choice.split(',')#[..2].map(look.item(it.int()))
		}
	}
	rate_text := if rate_games > 0 { pct(rate, 1, tr) } else { '' }
	args := {
		'champion': mine
		'opponent': theirs
		'pct':      rate_text
		'games':    tr.int(rate_games)
	}
	tip := if rate_games > 0 {
		tr.t(if rate > 52.0 {
			'lanecheck.tip_good'
		} else if rate < 48.0 {
			'lanecheck.tip_hard'
		} else {
			'lanecheck.tip_even'
		}, args)
	} else if found {
		tr.t('lanecheck.tip_none', args)
	} else {
		tr.t('lanecheck.tip_unknown', {})
	}
	queue := tr.t('lanecheck.queue.${game.game_queue_config_id}', {})
	card := render.LaneCheckCard{
		title:       tr.t('lanecheck.title', {})
		sub:         if role != '' { '${queue} · ${tr.t('role.${role}', {})}' } else { queue }
		mine:        look.square(me.champion_id)
		theirs:      if found { look.square(opp.champion_id) } else { '' }
		vs:          'VS'
		opponent:    if found { opp.riot_id.all_before('#') } else { tr.t('lanecheck.unknown', {}) }
		line:        line.join(' · ')
		rate_label:  if found { tr.t('lanecheck.against', args) } else { mine }
		rate:        rate_text
		value:       rate
		missing:     tr.t('stats.empty', {})
		runes_label: tr.t('lanecheck.runes', {})
		runes:       runes
		items_label: tr.t('lanecheck.items', {})
		items:       items
		tip:         tip
		splash:      if found { look.splash(opp.champion_id) } else { '' }
		trace:       tr.t('lanecheck.trace', {})
	}
	alt := [card.title, card.sub, '${mine} vs ${if found { theirs } else { '?' }}', card.line,
		tip].filter(it != '').join(' · ')
	return card.render(a.card_renderer()!)!, alt
}

fn (l StaticLook) rune_icon_of(id int) string {
	d := l.data or { return '' }
	rn := d.runes[id] or { return '' }
	return rn.icon
}
