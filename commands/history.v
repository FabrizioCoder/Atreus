module commands

import i18n
import json2
import render
import riot
import stats
import store
import time
import veyfert
import veyfert.discord

// /history (#31): recent matches, seven per page, Arena with its placement.

const history_per_page = 7
const history_pages = 3
// Games further apart than this are different sittings for the "this session" pill.
const history_session_gap = time.hour

pub enum HistoryQueue {
	solo    @[veyfert.Label: 'Solo/Duo']
	flex    @[veyfert.Label: 'Flex']
	normal  @[veyfert.Label: 'Normal']
	aram    @[veyfert.Label: 'ARAM']
	arena   @[veyfert.Label: 'Arena']
}

fn history_queue_of(name string) ?HistoryQueue {
	return match name {
		'solo' { HistoryQueue.solo }
		'flex' { HistoryQueue.flex }
		'normal' { HistoryQueue.normal }
		'aram' { HistoryQueue.aram }
		'arena' { HistoryQueue.arena }
		else { none }
	}
}

fn (q HistoryQueue) query(count int) riot.MatchIdsQuery {
	return match q {
		.solo {
			riot.MatchIdsQuery{
				count: count
				queue: 420
			}
		}
		.flex {
			riot.MatchIdsQuery{
				count: count
				queue: 440
			}
		}
		.normal {
			riot.MatchIdsQuery{
				count: count
				kind:  'normal'
			}
		}
		.aram {
			riot.MatchIdsQuery{
				count: count
				queue: 450
			}
		}
		// Riot filters by one queue and Arena has several: history_ids asks for each.
		.arena {
			riot.MatchIdsQuery{
				count: count
				queue: stats.arena_queues[0]
			}
		}
	}
}

// history_ids are the newest `count` matches of the queue picked, or of all of them.
fn history_ids(mut rc riot.Client, p riot.Platform, puuid string, picked ?HistoryQueue, count int) ![]string {
	q := picked or { return rc.match_ids(p, puuid, count: count)! }
	if q != .arena {
		return rc.match_ids(p, puuid, q.query(count))!
	}
	mut lists := [][]string{}
	for id in stats.arena_queues {
		lists << rc.match_ids(p, puuid, riot.MatchIdsQuery{
			count: count
			queue: id
		})!
	}
	return newest_ids(lists, count)
}

// newest_ids joins lists of match IDs. A platform numbers its games in order, so the number
// after the platform sorts them by time.
fn newest_ids(lists [][]string, count int) []string {
	mut out := []string{}
	for list in lists {
		out << list.filter(it !in out)
	}
	out.sort_with_compare(fn (a &string, b &string) int {
		x, y := a.all_after('_').u64(), b.all_after('_').u64()
		return if x > y {
			-1
		} else if x < y {
			1
		} else {
			0
		}
	})
	return out#[..count]
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'history', description: 'Recent matches of a player')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('history')]
pub struct History {
	app &App
mut:
	riot_id ?string       @[veyfert.Desc: 'Riot ID, like Name#TAG; your linked account when left out'; veyfert.MaxLength: 64]
	region  ?Region       @[veyfert.Desc: 'The account server; the server default when left out']
	user    ?discord.User @[veyfert.Desc: 'Someone with a linked account']
	queue   ?HistoryQueue @[veyfert.Desc: 'Only matches of this queue']
	cd      Cooldown
}

fn (c History) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	t := app.profile_target(c.riot_id, c.region, c.user, info)!
	caller := info.user_id
	queue := if q := c.queue { q.str() } else { '' }
	app.deferred(mut ctx, 'history', false, fn [app, t, caller, queue] (tr i18n.Translator) !veyfert.MessageOptions {
		p := app.resolve_target(t)!
		args := json2.encode(RankArgs{
			platform:  p.platform
			game_name: p.game_name
			tag_line:  p.tag_line
			puuid:     p.puuid
			queue:     queue
		})
		page := app.history_page(args, 0, false, tr)!
		return app.page_message('history', args, caller, 0, page, tr)!
	})!
}

fn (a &App) history_page(raw string, page int, fresh bool, tr i18n.Translator) !Page {
	args := json2.decode[RankArgs](raw)!
	p := region_of(args.platform) or { return error('history: bad platform ${args.platform}') }
	mut rc := a.riot_client()!
	if fresh {
		rc.forget_player(p, args.puuid, args.game_name, args.tag_line)
	}
	count := history_per_page * history_pages
	picked := history_queue_of(args.queue)
	ids := history_ids(mut rc, p, args.puuid, picked, count)!
	matches, lost := rc.matches_by_id(ids, matches_at_once)
	if lost > 0 {
		a.log.warn('history: matches unavailable', {
			'lost': json2.Any(lost)
		})
	}
	games := stats.games_of(args.puuid, matches)
	riot_id := '${args.game_name}#${args.tag_line}'
	if games.len == 0 {
		return UserError{
			key:  'history.none'
			args: {
				'riot_id': shown_id(args.game_name, args.tag_line)
			}
		}
	}
	pages := (games.len + history_per_page - 1) / history_per_page
	at := if page < 0 || page >= pages { 0 } else { page }
	shown := games[at * history_per_page..if (at + 1) * history_per_page < games.len {
		(at + 1) * history_per_page
	} else {
		games.len
	}]
	// LP deltas need recorded snapshots around each game (#49).
	mut snaps := a.snapshots
	since := games.last().ended.add(-24 * time.hour)
	mut deltas := map[string]int{}
	for queue_id, queue in {
		420: riot.queue_solo
		440: riot.queue_flex
	} {
		history := snaps.history(args.puuid, queue, since) or { []store.LpSnapshot{} }
		for id, d in stats.lp_deltas(games, history, queue_id) {
			deltas[id] = d
		}
	}
	look := a.static_look(tr)
	mut rows := []render.HistoryRow{}
	for g in shown {
		rows << history_row(g, deltas, look, tr)
	}
	rec := stats.record(shown.filter(!it.is_arena()).map(it.win))
	lines := stats.champion_lines(shown)
	// Arena has places instead of wins; a page with nothing else shows the average one.
	all_arena := shown.all(it.is_arena())
	average := if all_arena { tr.decimal(average_place(shown), 1) } else { '' }
	mut pills := [
		if all_arena {
			render.Pill{
				text: tr.t('history.average_place', {
					'n': average
				})
				kind: .hot
			}
		} else {
			render.Pill{
				text: tr.t('profile.record', {
					'wins':   rec.wins.str()
					'losses': rec.losses.str()
				})
				kind: .win
			}
		},
		render.Pill{
			text: tr.t('history.kda', {
				'kda': tr.decimal(kda_of(shown), 1)
			})
			kind: .neutral
		},
	]
	mut session := 0
	mut known := false
	for g in stats.session_games(games, history_session_gap) {
		if d := deltas[g.match_id] {
			session += d
			known = true
		}
	}
	if known {
		pills << render.Pill{
			text: tr.t('history.session', {
				'lp': signed(session)
			})
			kind: .accent
		}
	}
	labels := []string{len: pages, init: tr.t('history.page', {
		'n': (index + 1).str()
	})}
	card := render.HistoryCard{
		command: card_command('history', tr)
		meta:    tr.t('history.meta', {
			'queue': if pq := picked {
				tr.t('cmd.history.opt.queue.choice.${pq}', {})
			} else {
				tr.t('history.all', {})
			}
			'count': shown.len.str()
		})
		trace:   tr.t('history.trace', {
			'riot_id': riot_id
			'page':    (at + 1).str()
			'pages':   pages.str()
		})
		splash:  look.splash(if lines.len > 0 { lines[0].champion } else { 0 })
		name:    args.game_name
		tag:     '#${args.tag_line}'
		pills:   pills
		rows:    rows
		show_lp: deltas.len > 0
	}
	r := a.card_renderer()!
	return Page{
		image:   card.render(r)!
		alt:     tr.t('history.alt', {
			'riot_id': riot_id
			'page':    (at + 1).str()
		})
		summary: tr.t(if all_arena { 'history.summary_arena' } else { 'history.summary' }, {
			'riot_id': shown_id(args.game_name, args.tag_line)
			'region':  p.short()
			'wins':    rec.wins.str()
			'losses':  rec.losses.str()
			'n':       average
		})
		labels:  labels
	}
}

// average_place is the average Arena placement.
fn average_place(games []stats.Game) f64 {
	mut sum, mut n := 0, 0
	for g in games {
		if g.placement > 0 {
			sum += g.placement
			n++
		}
	}
	return if n == 0 { 0.0 } else { f64(sum) / f64(n) }
}

// kda_of leaves Arena out, whose fights never stop, unless there is nothing else.
fn kda_of(games []stats.Game) f64 {
	mut k, mut d, mut a := 0, 0, 0
	all_arena := games.all(it.is_arena())
	for g in games {
		if g.is_arena() && !all_arena {
			continue
		}
		k += g.kills
		d += g.deaths
		a += g.assists
	}
	return f64(k + a) / f64(if d == 0 { 1 } else { d })
}

fn signed(n int) string {
	return if n > 0 { '+${n}' } else { n.str() }
}

fn history_row(g stats.Game, deltas map[string]int, look StaticLook, tr i18n.Translator) render.HistoryRow {
	queue := queue_name(g.queue, tr)
	items := g.items.map(if it == 0 { '' } else { look.item(it) })
	when := history_ago(time.now() - g.ended, tr)
	if g.is_arena() {
		return render.HistoryRow{
			result:   .arena
			square:   look.square(g.champion)
			title:    tr.t('queue.arena', {})
			sub:      '${g.seconds / 60}:${g.seconds % 60:02}'
			main:     if g.placement > 0 { place(g.placement, tr) } else { '' }
			main_sub: '${g.kills} / ${g.deaths} / ${g.assists}'
			detail:   if g.mates.len > 0 { tr.t('history.with', {}) } else { '' }
			mates:    g.mates.map(look.square(it))
			items:    items
			ago:      when
		}
	}
	line := stats.ChampionLine{
		games:   1
		kills:   g.kills
		deaths:  g.deaths
		assists: g.assists
		cs:      g.cs
		minutes: g.minutes
	}
	delta := deltas[g.match_id] or { 0 }
	return render.HistoryRow{
		result:   if g.win { .win } else { .loss }
		square:   look.square(g.champion)
		title:    tr.t(if g.win { 'history.win' } else { 'history.loss' }, {})
		sub:      '${queue} · ${g.seconds / 60}:${g.seconds % 60:02}'
		main:     '${g.kills} / ${g.deaths} / ${g.assists}'
		main_sub: '${tr.decimal(line.kda(), 1)} KDA'
		detail:   '${g.cs} CS · ${tr.decimal(line.cs_per_min(), 1)}'
		items:    items
		lp:       if g.match_id in deltas { signed(delta) } else { '' }
		lp_up:    delta >= 0
		ago:      when
	}
}

// queue_name is a queue's short name, 'Other' for queues without one.
fn queue_name(id int, tr i18n.Translator) string {
	key := 'queue.id.${id}'
	return if tr.has(key) { tr.t(key, {}) } else { tr.t('queue.other', {}) }
}

// game_result is how a game ended for the player: the place in Arena, a win or a loss elsewhere.
fn game_result(g stats.Game, tr i18n.Translator) string {
	if g.placement > 0 {
		return place(g.placement, tr)
	}
	return tr.t(if g.win { 'lastplayed.win' } else { 'lastplayed.loss' }, {})
}

// place is an Arena placement: 3rd place, 3.º lugar.
fn place(n int, tr i18n.Translator) string {
	return tr.t('history.place', {
		'ordinal': ordinal(n, 'º', tr)
	})
}

// ordinal is written per language: 3rd in English; 3.º or 3.ª in Spanish, by what it counts.
fn ordinal(n int, es string, tr i18n.Translator) string {
	if tr.locale.lang == .es {
		return '${n}.${es}'
	}
	return n.str() + if n % 100 in [11, 12, 13] {
		'th'
	} else {
		match n % 10 {
			1 { 'st' }
			2 { 'nd' }
			3 { 'rd' }
			else { 'th' }
		}
	}
}

// history_ago: minutes and hours today, "yesterday", then days.
fn history_ago(dur time.Duration, tr i18n.Translator) string {
	if dur >= 24 * time.hour && dur < 48 * time.hour {
		return tr.t('time.yesterday', {})
	}
	return ago(dur, tr)
}

fn (l StaticLook) item(id int) string {
	st := l.store or { return '' }
	if l.patch == '' {
		return ''
	}
	return existing_file(st.item_icon(l.patch, id))
}
