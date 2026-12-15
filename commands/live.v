module commands

import i18n
import json2
import render
import riot
import stats
import time
import veyfert
import veyfert.discord

// /live (#33): the game a player is in now, from spectator-v5. Page 1 has the teams with each
// player's rank and their win rate on the champion; page 2 the bans, runes, spells and recent
// form. Ranks cost one league-v4 call per player, at most `live_rank_calls`, through the cache.
// Win rates, form and the insight line come from matches already in the cache only: /live never
// fetches match history for ten players.

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'live', description: 'The game a player is in right now')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('live')]
pub struct LiveCommand {
	app &App
mut:
	riot_id ?string       @[veyfert.Desc: 'Riot ID, like Name#TAG; your linked account when left out'; veyfert.MaxLength: 64]
	region  ?Region       @[veyfert.Desc: 'The account server; the server default when left out']
	user    ?discord.User @[veyfert.Desc: 'Someone with a linked account']
	cd      Cooldown
}

// The most league-v4 calls one /live makes: one per player of a 5v5.
const live_rank_calls = 10

fn (c LiveCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	t := app.profile_target(c.riot_id, c.region, c.user, info)!
	caller := info.user_id
	app.deferred(mut ctx, 'live', false, fn [app, t, caller] (tr i18n.Translator) !veyfert.MessageOptions {
		args := json2.encode(app.resolve_target(t)!)
		return app.page_message('live', args, caller, 0, app.live_page(args, 0, false, tr)!,
			tr)!
	})!
}

// LiveLine is one participant with what Atreus knows about them.
struct LiveLine {
	part  riot.CurrentParticipant
	entry ?riot.LeagueEntry
	games []stats.Game // cached recent games, newest first
}

fn (l LiveLine) name(look StaticLook) string {
	if l.part.riot_id != '' {
		return l.part.riot_id.all_before('#')
	}
	return look.champion_name(l.part.champion_id, '')
}

fn (l LiveLine) on_champion() []stats.Game {
	return l.games.filter(it.champion == l.part.champion_id)
}

// live_ranked is whether ranks mean something in this game: matchmade Summoner's Rift.
fn live_ranked(g riot.CurrentGame) bool {
	return !g.game_type.starts_with('CUSTOM') && g.map_id == 11
}

// live_clock is the time since the game started, '12:40', or '' while it loads. Riot's
// gameLength lags by the cache time, so the start time is used when it is plausible; a clock
// that is off (more than 3 hours, or in the future) falls back to gameLength.
fn live_clock(g riot.CurrentGame, now time.Time) string {
	since := (now.unix_milli() - g.game_start_time) / 1000
	secs := if g.game_start_time > 0 && since >= 0 && since < 3 * 3600 {
		since
	} else {
		i64(g.game_length)
	}
	if secs <= 0 {
		return ''
	}
	return '${secs / 60}:${secs % 60:02}'
}

// short_rank is the rank as a row shows it: 'E2 · 67 LP', 'M · 120 LP'.
fn short_rank(e riot.LeagueEntry, tr i18n.Translator) string {
	division := match e.rank {
		'I' { '1' }
		'II' { '2' }
		'III' { '3' }
		'IV' { '4' }
		else { '' }
	}
	tier := tr.t('tier.short.${e.tier.to_upper()}', {})
	d := if stats.is_apex(e.tier) { '' } else { division }
	return '${tier}${d} · ${tr.int(e.league_points)} LP'
}

// live_average is a team's average rank among its ranked players, '' when none is ranked.
fn live_average(lines []LiveLine, tr i18n.Translator) string {
	mut sum := 0.0
	mut n := 0
	for l in lines {
		e := l.entry or { continue }
		v := stats.ladder_value(e.tier, e.rank, e.league_points) or { continue }
		sum += v
		n++
	}
	if n == 0 {
		return ''
	}
	tier, division := stats.ladder_tier(sum / n)
	return rank_name(tier, division, tr)
}

// live_insights finds what stands out in the cached games: a one-trick (half or more of 5+
// games on this champion) and win streaks of 3 or more. At most two, one-tricks first.
fn live_insights(lines []LiveLine, look StaticLook, tr i18n.Translator) []string {
	mut tricks := []string{}
	mut streaks := []string{}
	for l in lines {
		if l.games.len >= 5 {
			share := f64(l.on_champion().len) / f64(l.games.len)
			if share >= 0.5 {
				tricks << tr.t('live.onetrick', {
					'name':     l.name(look)
					'champion': look.champion_name(l.part.champion_id, '')
					'share':    tr.percent(share, 0)
				})
			}
		}
		st := stats.streak(l.games.map(it.win))
		if st.win && st.count >= 3 {
			streaks << tr.p('live.streak', st.count, {
				'name': l.name(look)
			})
		}
	}
	mut out := tricks.clone()
	out << streaks
	return out#[..2]
}

// live_is_arena is whether the game is Arena, whose players Riot lists as one team of 18.
fn live_is_arena(g riot.CurrentGame) bool {
	return g.game_mode == 'CHERRY' || g.game_queue_config_id in stats.arena_queues
}

fn (a &App) live_page(raw string, page int, fresh bool, tr i18n.Translator) !Page {
	args := json2.decode[ProfileArgs](raw)!
	p := region_of(args.platform) or { return error('live: bad platform ${args.platform}') }
	mut rc := a.riot_client()!
	if fresh {
		rc.forget_player(p, args.puuid, args.game_name, args.tag_line)
	}
	riot_id := shown_id(args.game_name, args.tag_line)
	g, playing := rc.active_game(p, args.puuid)!
	if !playing {
		return UserError{
			key:  'live.not_in_game'
			args: {
				'riot_id': riot_id
			}
		}
	}
	ranked := live_ranked(g)
	queue := if g.game_queue_config_id == 440 { 'RANKED_FLEX_SR' } else { 'RANKED_SOLO_5x5' }
	mut lines := []LiveLine{}
	mut calls := 0
	for part in g.participants {
		mut entry := ?riot.LeagueEntry(none)
		mut games := []stats.Game{}
		if part.puuid != '' && !part.bot {
			if ranked && calls < live_rank_calls {
				calls++
				entries := rc.league_entries(p, part.puuid) or {
					a.log.warn('live: league entries', {
						'error': err.msg()
					})
					[]riot.LeagueEntry{}
				}
				for e in entries {
					if e.queue_type == queue {
						entry = e
					}
				}
			}
			ids := rc.cached_match_ids(p, part.puuid, profile_games) or { []string{} }
			mut matches := []riot.Match{}
			for id in ids {
				matches << rc.cached_match(id) or { continue }
			}
			games = stats.games_of(part.puuid, matches)
		}
		lines << LiveLine{
			part:  part
			entry: entry
			games: games
		}
	}
	look := a.static_look(tr)
	me := g.participants.filter(it.puuid == args.puuid)
	my_champion := if me.len > 0 { look.champion_name(me[0].champion_id, '') } else { '' }
	arena := live_is_arena(g)
	mut teams := []render.LiveTeam{}
	mut champions := []string{}
	if arena {
		// The live API does not say who teams with whom: one list, in two columns.
		champions << lines.map(look.champion_name(it.part.champion_id, '')).join(', ')
		half := (lines.len + 1) / 2
		for i, column in [lines[..half], lines[half..]] {
			mut players := []render.LivePlayer{}
			for l in column {
				players << render.LivePlayer{
					...a.live_player(l, l.part.puuid == args.puuid, false, look, tr)
					sub: look.champion_name(l.part.champion_id, '')
				}
			}
			teams << render.LiveTeam{
				title:   if i == 0 { tr.p('live.players', lines.len, {}) } else { '' }
				color:   render.coral
				players: players
			}
		}
	}
	for ti, team_id in if arena { []int{} } else { [100, 200] } {
		team := lines.filter(it.part.team_id == team_id)
		champions << team.map(look.champion_name(it.part.champion_id, '')).join(', ')
		mut ban_files := []string{}
		if g.banned_champions.len > 0 {
			mut bans := g.banned_champions.filter(it.team_id == team_id)
			bans.sort(a.pick_turn < b.pick_turn)
			for b in bans#[..5] {
				ban_files << if b.champion_id > 0 { look.square(b.champion_id) } else { '' }
			}
			for ban_files.len < 5 {
				ban_files << ''
			}
		}
		teams << render.LiveTeam{
			title:   tr.t(if ti == 0 { 'live.blue' } else { 'live.red' }, {})
			color:   if ti == 0 { render.blue_team } else { render.red_team }
			players: team.map(a.live_player(it, it.part.puuid == args.puuid, ranked, look,
				tr))
			bans:    ban_files
			average: if ranked { live_average(team, tr) } else { '' }
		}
	}
	queue_label := if g.game_type.starts_with('CUSTOM') {
		tr.t('live.custom', {})
	} else if arena {
		tr.t('queue.arena', {})
	} else {
		queue_name(g.game_queue_config_id, tr)
	}
	map_key := 'live.map.${g.map_id}'
	meta := if tr.has(map_key) && !arena {
		'${tr.t(map_key, {})} · ${queue_label}'
	} else {
		queue_label
	}
	tabs := render.LiveTabs{
		command: card_command('live', tr)
		// Arena has no runes, and its spells are the same for everyone.
		labels:  if arena {
			[tr.t('live.tab.players', {})]
		} else {
			[tr.t('live.tab.teams', {}), tr.t('live.tab.runes', {})]
		}
		meta:    meta
		trace:   tr.t(if ranked { 'live.trace' } else { 'live.trace_unranked' }, {
			'riot_id': '${args.game_name}#${args.tag_line}'
		})
	}
	r := a.card_renderer()!
	image := if page == 1 && !arena {
		render.LiveRunes{
			tabs:        tabs
			bans_label:  tr.t('live.bans', {})
			runes_label: tr.t('live.runes', {})
			form_label:  tr.t('live.form', {})
			teams:       teams
			insight:     live_insights(lines, look, tr).join(' · ')
		}.render(r)!
	} else {
		length := live_clock(g, time.now())
		render.LiveTeams{
			tabs:      tabs
			status:    tr.t('live.status', {})
			clock:     if length == '' { tr.t('live.loading', {}) } else { length }
			playing:   tr.t('live.playing', {
				'name':     args.game_name
				'champion': my_champion
			})
			wr_label:  tr.t('live.wr', {})
			avg_label: tr.t('live.average', {})
			vs:        tr.t('live.vs', {})
			note:      if arena { tr.t('live.arena_note', {}) } else { '' }
			teams:     teams
		}.render(r)!
	}
	return Page{
		image:   image
		alt:     if arena {
			tr.t('live.alt_arena', {
				'riot_id':   riot_id
				'champions': champions[0]
			})
		} else {
			tr.t('live.alt', {
				'riot_id': riot_id
				'blue':    champions[0]
				'red':     champions[1]
			})
		}
		summary: tr.t('live.summary', {
			'riot_id':  riot_id
			'champion': my_champion
			'queue':    queue_label
			'when':     if g.game_start_time > 0 {
				' · <t:${g.game_start_time / 1000}:R>'
			} else {
				''
			}
		})
		labels:  tabs.labels
	}
}

fn (a &App) live_player(l LiveLine, me bool, ranked bool, look StaticLook, tr i18n.Translator) render.LivePlayer {
	part := l.part
	champion := look.champion_name(part.champion_id, '')
	role := if part.spell1_id == smite || part.spell2_id == smite {
		'JUNGLE'
	} else {
		stats.main_role(l.games)
	}
	mut rank, mut emblem := '', ''
	if ranked {
		if e := l.entry {
			rank = short_rank(e, tr)
			emblem = look.emblem(e.tier)
		} else if part.puuid != '' && !part.bot {
			rank = tr.t('live.unranked', {})
		}
	}
	on := l.on_champion()
	mut wr := ''
	mut good := false
	if on.len > 0 {
		rate := stats.record(on.map(it.win)).rate()
		wr = '${tr.percent(rate, 0)} · ${on.len}'
		good = rate >= 0.55
	}
	mut keystone, mut tree := '', ''
	if st := look.store {
		if d := look.data {
			if part.perks.perk_ids.len > 0 {
				if k := d.runes[part.perks.perk_ids[0]] {
					keystone = existing_file(st.rune_icon(look.patch, k.icon))
				}
			}
			if t := d.tree(part.perks.perk_sub_style) {
				tree = existing_file(st.rune_icon(look.patch, t.icon))
			}
		}
	}
	return render.LivePlayer{
		square:   look.square(part.champion_id)
		name:     l.name(look)
		sub:      if part.bot {
			tr.t('live.bot', {})
		} else if role != '' {
			tr.t('role.${role}', {})
		} else {
			champion
		}
		champion: champion
		emblem:   emblem
		rank:     rank
		wr:       wr
		wr_good:  good
		keystone: keystone
		tree:     tree
		spell1:   look.spell(part.spell1_id)
		spell2:   look.spell(part.spell2_id)
		form:     stats.form(l.games, 5)
		me:       me
	}
}
