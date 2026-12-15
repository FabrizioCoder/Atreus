module commands

import i18n
import json2
import math
import render
import riot
import stats
import store
import time
import veyfert
import veyfert.discord

// /match (#32): one game in depth. Summary, scoreboard and timeline; Arena has the augments
// instead of the timeline, and a remake only the summary.

const match_pages = ['summary', 'scoreboard', 'timeline']
const arena_pages = ['summary', 'scoreboard', 'augments']

// `match` is a V keyword
@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'match', description: 'One recent match in depth')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('match_')]
pub struct MatchCommand {
	app &App
mut:
	riot_id ?string       @[veyfert.Desc: 'Riot ID, like Name#TAG; your linked account when left out'; veyfert.MaxLength: 64]
	region  ?Region       @[veyfert.Desc: 'The account server; the server default when left out']
	user    ?discord.User @[veyfert.Desc: 'Someone with a linked account']
	number  ?int          @[veyfert.Desc: 'Which recent match: 1 is the last one'; veyfert.Min: 1; veyfert.Max: 20]
	cd      Cooldown
}

struct MatchArgs {
	platform  string
	game_name string
	tag_line  string
	puuid     string
	match_id  string
	number    int
}

fn (c MatchCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	t := app.profile_target(c.riot_id, c.region, c.user, info)!
	caller := info.user_id
	number := c.number or { 1 }
	app.deferred(mut ctx, 'match', false, fn [app, t, caller, number] (tr i18n.Translator) !veyfert.MessageOptions {
		p := app.resolve_target(t)!
		platform := region_of(p.platform) or { return error('match: bad platform') }
		mut rc := app.riot_client()!
		ids := rc.match_ids(platform, p.puuid, count: number)!
		if ids.len < number {
			return UserError{
				key:  'match.none'
				args: {
					'riot_id': shown_id(p.game_name, p.tag_line)
					'count':   ids.len.str()
				}
			}
		}
		args := json2.encode(MatchArgs{
			platform:  p.platform
			game_name: p.game_name
			tag_line:  p.tag_line
			puuid:     p.puuid
			match_id:  ids[number - 1]
			number:    number
		})
		page := app.match_page(args, 0, false, tr)!
		return app.page_message('match', args, caller, 0, page, tr)!
	})!
}

fn match_labels(m riot.Match, tr i18n.Translator) []string {
	pages := if m.info.remake() {
		match_pages[..1]
	} else if stats.is_arena(m) {
		arena_pages
	} else {
		match_pages
	}
	return pages.map(tr.t('match.tab.${it}', {}))
}

// match_queue is the queue's short name; an Arena queue newer than Atreus is still Arena.
fn match_queue(m riot.Match, tr i18n.Translator) string {
	return if stats.is_arena(m) { tr.t('queue.arena', {}) } else { queue_name(m.info.queue_id, tr) }
}

fn (a &App) match_page(raw string, page int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[MatchArgs](raw)!
	mut rc := a.riot_client()!
	m := rc.match_by_id(args.match_id) or {
		if riot.is_not_found(err) {
			return UserError{
				key: 'match.gone'
			}
		}
		return err
	}
	me := stats.participant(m, args.puuid) or { return error('match: player not in the match') }
	arena := stats.is_arena(m)
	look := if arena { a.arena_look(tr) } else { a.static_look(tr) }
	labels := match_labels(m, tr)
	at := if page < 0 || page >= labels.len { 0 } else { page }
	riot_id := '${args.game_name}#${args.tag_line}'
	length := '${m.info.game_duration / 60}:${m.info.game_duration % 60:02}'
	queue := match_queue(m, tr)
	ended := time.unix_milli(if m.info.game_end_timestamp > 0 {
		m.info.game_end_timestamp
	} else {
		m.info.game_creation + m.info.game_duration * 1000
	})
	tabs := render.MatchTabs{
		command: card_command('match', tr)
		labels:  labels
		meta:    '${queue} · ${length} · ${ago(time.now() - ended, tr)}'
		short:   '${queue} · ${length}'
		trace:   tr.t('match.trace', {
			'riot_id':  riot_id
			'match_id': m.metadata.match_id
			'next':     (args.number + 1).str()
		})
	}
	r := a.card_renderer()!
	img := match at {
		1 {
			a.match_scoreboard(m, me, tabs, look, tr).render(r)!
		}
		2 {
			if arena {
				a.match_augments(m, me, tabs, look, tr).render(r)!
			} else {
				timeline := rc.timeline(m.metadata.match_id)!
				match_timeline(m, timeline, me, tabs, look, tr).render(r)!
			}
		}
		else {
			a.match_summary(m, me, tabs, look, tr).render(r)!
		}
	}
	result := if m.info.remake() {
		tr.t('match.remake', {})
	} else if arena {
		place(me.placement, tr)
	} else {
		tr.t(if me.win { 'history.win' } else { 'history.loss' }, {})
	}
	return Page{
		image:   img
		alt:     tr.t('match.alt', {
			'riot_id': riot_id
			'page':    labels[at]
		})
		summary: tr.t('match.summary', {
			'riot_id':  shown_id(args.game_name, args.tag_line)
			'champion': look.champion_name(me.champion_id, me.champion_name)
			'result':   result
			'kda':      '${me.kills}/${me.deaths}/${me.assists}'
			'queue':    queue
			'length':   length
		})
		labels:  labels
	}
}

fn (l StaticLook) spell(key int) string {
	st := l.store or { return '' }
	d := l.data or { return '' }
	sp := d.spells[key] or { return '' }
	return existing_file(st.spell_icon(l.patch, sp))
}

fn (a &App) match_summary(m riot.Match, me riot.Participant, tabs render.MatchTabs, look StaticLook, tr i18n.Translator) render.MatchSummary {
	minutes := math.max(1.0, f64(m.info.game_duration) / 60.0)
	score := stats.score_of(m, me)
	arena := stats.is_arena(m)
	remake := m.info.remake()
	mut role := []string{}
	if me.team_position != '' {
		role << tr.t('role.${me.team_position}', {})
	}
	if opp := stats.lane_opponent(m, me) {
		role << tr.t('match.vs', {
			'champion': look.champion_name(opp.champion_id, opp.champion_name)
		})
	}
	if arena {
		mates := m.info.participants.filter(it.participant_id != me.participant_id
			&& stats.side_of(it) == stats.side_of(me))
		if mates.len > 0 {
			role << tr.t('match.with', {
				'champions': mates.map(look.champion_name(it.champion_id, it.champion_name)).join(' + ')
			})
		}
	}
	// LP comes from the snapshots around this game (#49), when there are any.
	mut lp := ''
	mut up := true
	queue := match m.info.queue_id {
		420 { riot.queue_solo }
		440 { riot.queue_flex }
		else { '' }
	}
	if queue != '' && !remake {
		games := stats.games_of(me.puuid, [m])
		mut snaps := a.snapshots
		history := snaps.history(me.puuid, queue, games[0].ended.add(-3 * time.hour)) or {
			[]store.LpSnapshot{}
		}
		if d := stats.lp_deltas(games, history, m.info.queue_id)[m.metadata.match_id] {
			lp = '${signed(d)} LP'
			up = d >= 0
		}
	}
	kda := f64(me.kills + me.assists) / f64(if me.deaths == 0 { 1 } else { me.deaths })
	is_mvp := stats.mvp(m) == me.puuid
	return render.MatchSummary{
		tabs:           tabs
		splash:         look.splash(me.champion_id)
		result:         if remake {
			tr.t('match.remake', {})
		} else if arena {
			place(me.placement, tr)
		} else {
			tr.t(if me.win { 'history.win' } else { 'history.loss' }, {})
		}
		outcome:        if arena {
			render.RowResult.arena
		} else if me.win {
			render.RowResult.win
		} else {
			render.RowResult.loss
		}
		remake:         remake
		champion:       look.champion_name(me.champion_id, me.champion_name)
		role:           role.join(' · ')
		lp:             lp
		lp_up:          up
		kda_label:      'K / D / A'
		kda:            '${me.kills} / ${me.deaths} / ${me.assists}'
		ratio:          '${tr.decimal(kda, 2)} KDA'
		stats:          summary_stats(me, score, minutes, arena, taken_share(m, me), tr)
		items_label:    tr.t('match.items', {})
		items:          [me.item0, me.item1, me.item2, me.item3, me.item4, me.item5].map(if it == 0 {
			''
		} else {
			look.item(it)
		})
		spells:         [look.spell(me.summoner1_id), look.spell(me.summoner2_id)]
		augments_label: tr.t('match.tab.augments', {})
		// An augment without a name would be an empty line.
		augments:       if arena {
			me.augments().map(look.augment(it)).filter(it.name != '')
		} else {
			[]render.AugmentTile{}
		}
		score:          if remake {
			''
		} else {
			tr.t(if is_mvp { 'match.mvp' } else { 'match.score' }, {
				'score': score.value.str()
			})
		}
		mvp:            is_mvp
		highlight:      highlight_text(score, me, minutes, tr)
	}
}

// taken_share is the part of the team's damage taken that went to one player.
fn taken_share(m riot.Match, me riot.Participant) f64 {
	mut total := 0
	for p in m.info.participants {
		if stats.side_of(p) == stats.side_of(me) {
			total += p.total_damage_taken
		}
	}
	return if total == 0 { 0.0 } else { f64(me.total_damage_taken) / f64(total) }
}

// summary_stats are the four tiles of the summary. Arena has no minions and no wards: gold and
// damage taken replace them.
fn summary_stats(me riot.Participant, score stats.Score, minutes f64, arena bool, taken f64, tr i18n.Translator) []render.MatchStat {
	damage := render.MatchStat{tr.t('match.damage', {}), compact(me.total_damage_dealt_to_champions,
		tr), tr.t('match.team_share', {
		'pct': tr.percent(score.dmg_share, 0)
	})}
	kp := render.MatchStat{'KP', tr.percent(score.kp, 0), '${score.involved} / ${score.kills}'}
	if arena {
		return [
			render.MatchStat{tr.t('match.gold', {}), compact(me.gold_earned, tr), tr.t('match.per_min', {
				'n': tr.int(int(f64(me.gold_earned) / minutes))
			})},
			damage,
			kp,
			render.MatchStat{tr.t('match.taken', {}), compact(me.total_damage_taken, tr), tr.t('match.team_share', {
				'pct': tr.percent(taken, 0)
			})},
		]
	}
	return [
		render.MatchStat{'CS', me.cs().str(), tr.t('match.per_min', {
			'n': tr.decimal(f64(me.cs()) / minutes, 1)
		})},
		damage,
		kp,
		render.MatchStat{tr.t('match.vision', {}), me.vision_score.str(), tr.t('match.per_min', {
			'n': tr.decimal(f64(me.vision_score) / minutes, 1)
		})},
	]
}

fn highlight_text(s stats.Score, me riot.Participant, minutes f64, tr i18n.Translator) string {
	return match s.highlight {
		.kill_participation {
			tr.t('match.hl.kp', {
				'involved': s.involved.str()
				'kills':    s.kills.str()
			})
		}
		.damage {
			tr.t('match.hl.damage', {
				'pct': tr.percent(s.dmg_share, 0)
			})
		}
		.deathless {
			if me.deaths == 0 {
				tr.t('match.hl.deathless', {})
			} else {
				tr.t('match.hl.kda', {
					'kda': '${me.kills}/${me.deaths}/${me.assists}'
				})
			}
		}
		.vision {
			tr.t('match.hl.vision', {
				'n': tr.decimal(f64(me.vision_score) / minutes, 1)
			})
		}
		.farm {
			tr.t('match.hl.farm', {
				'n': tr.decimal(f64(me.cs()) / minutes, 1)
			})
		}
	}
}

fn team_color(team int) string {
	return if team == stats.blue { render.blue_team } else { render.red_team }
}

// ScoreRows makes the rows of a scoreboard. It is a struct, and name_in a function, because V never
// frees what a closure captures: closures here would keep the whole match.
struct ScoreRows {
	m    riot.Match
	me   riot.Participant
	best string
	top  int
	look StaticLook
	tr   i18n.Translator
}

fn (r ScoreRows) row(p riot.Participant) render.ScoreRow {
	mine := p.puuid == r.me.puuid
	return render.ScoreRow{
		square:   r.look.square(p.champion_id)
		name:     if p.riot_id_game_name != '' {
			p.riot_id_game_name
		} else {
			r.look.champion_name(p.champion_id, p.champion_name)
		}
		kda:      '${p.kills} / ${p.deaths} / ${p.assists}'
		cs:       '${p.cs()} CS'
		damage:   f64(p.total_damage_dealt_to_champions) / f64(r.top)
		dmg:      compact(p.total_damage_dealt_to_champions, r.tr)
		items:    [p.item0, p.item1, p.item2, p.item3, p.item4, p.item5].map(if it == 0 {
			''
		} else {
			r.look.item(it)
		})
		me:       mine
		augments: p.augments().map(r.look.augment(it))
		note:     if !mine {
			''
		} else if p.puuid == r.best {
			r.tr.t('match.you_mvp', {
				'score': stats.score_of(r.m, p).value.str()
			})
		} else {
			r.tr.t('match.you', {})
		}
	}
}

fn (a &App) match_scoreboard(m riot.Match, me riot.Participant, tabs render.MatchTabs, look StaticLook, tr i18n.Translator) render.MatchScoreboard {
	mut top := 1
	for p in m.info.participants {
		top = math.max(top, p.total_damage_dealt_to_champions)
	}
	best := stats.mvp(m)
	r := ScoreRows{
		m:    m
		me:   me
		best: best
		top:  top
		look: look
		tr:   tr
	}
	damage_label := tr.t('match.damage_champions', {})
	if stats.is_arena(m) {
		return render.MatchScoreboard{
			tabs:         tabs
			damage_label: tr.t('match.damage', {})
			grid:         true
			teams:        arena_teams(m, r, tr)
		}
	}
	mut teams := []render.TeamBlock{}
	mut sides := [stats.blue, stats.red]
	if m.info.teams.any(it.team_id == stats.red && it.win) {
		sides = [stats.red, stats.blue]
	}
	for side in sides {
		players := m.info.participants.filter(it.team_id == side)
		mut k, mut d, mut a_, mut gold := 0, 0, 0, 0
		for p in players {
			k += p.kills
			d += p.deaths
			a_ += p.assists
			gold += p.gold_earned
		}
		won := players.len > 0 && players[0].win
		teams << render.TeamBlock{
			title:  tr.t(if won { 'match.team_won' } else { 'match.team_lost' }, {
				'team': tr.t(if side == stats.blue { 'match.blue' } else { 'match.red' }, {})
			})
			win:    won
			color:  team_color(side)
			totals: tr.t('match.totals', {
				'kda':  '${k} / ${d} / ${a_}'
				'gold': tr.decimal(f64(gold) / 1000, 1) + 'K'
			})
			rows:   players.map(r.row(it))
		}
	}
	return render.MatchScoreboard{
		tabs:         tabs
		damage_label: damage_label
		items_label:  tr.t('match.items', {})
		teams:        teams
	}
}

// match_augments is the scoreboard of Arena with every player's augments.
fn (a &App) match_augments(m riot.Match, me riot.Participant, tabs render.MatchTabs, look StaticLook, tr i18n.Translator) render.MatchScoreboard {
	return render.MatchScoreboard{
		...a.match_scoreboard(m, me, tabs, look, tr)
		augments: true
	}
}

// arena_teams are the teams of an Arena game by placement: six of three, or eight duos.
fn arena_teams(m riot.Match, r ScoreRows, tr i18n.Translator) []render.TeamBlock {
	mut by := map[int][]riot.Participant{}
	for p in m.info.participants {
		by[stats.side_of(p)] << p
	}
	mut teams := by.values()
	teams.sort(a[0].placement < b[0].placement)
	mut out := []render.TeamBlock{}
	for team in teams {
		mut gold := 0
		for p in team {
			gold += p.gold_earned
		}
		out << render.TeamBlock{
			title:  place(team[0].placement, tr)
			win:    team[0].win
			color:  if team[0].win { render.win } else { render.loss }
			totals: tr.t('match.arena_gold', {
				'gold': tr.decimal(f64(gold) / 1000, 1) + 'K'
			})
			rows:   team.map(r.row(it))
		}
	}
	return out
}

fn clock(ms int) string {
	s := ms / 1000
	return '${s / 60}:${s % 60:02}'
}

fn name_in(m riot.Match, look StaticLook, id int) string {
	for p in m.info.participants {
		if p.participant_id == id {
			return if p.riot_id_game_name != '' {
				p.riot_id_game_name
			} else {
				look.champion_name(p.champion_id, p.champion_name)
			}
		}
	}
	return ''
}

fn match_timeline(m riot.Match, t riot.Timeline, me riot.Participant, tabs render.MatchTabs, look StaticLook, tr i18n.Translator) render.MatchTimeline {
	lead := stats.gold_lead(t, m)
	mut max_i := 0
	for i, v in lead {
		if math.abs(v) > math.abs(lead[max_i]) {
			max_i = i
		}
	}
	objs := stats.objectives(t, m)
	marks := objs.map(render.LaneMark{
		minute: f64(it.ms) / 60000.0
		color:  team_color(it.team)
		letter: tr.t('match.mark.${it.kind}', {})
	})
	team_name := fn [tr] (team int) string {
		return tr.t(if team == stats.blue { 'match.blue_short' } else { 'match.red_short' }, {})
	}
	mut tiles := []render.FactTile{}
	if fb := first_of(objs, .first_blood) {
		tiles << render.FactTile{tr.t('match.first_blood', {}), clock(fb.ms), '${team_name(fb.team)} · ${name_in(m, look, fb.killer)}', false}
	} else {
		tiles << render.FactTile{tr.t('match.first_blood', {}), '—', '', false}
	}
	dragons := objs.filter(it.kind == .dragon)
	soul_name, soul_team := stats.soul(t)
	tiles << render.FactTile{tr.t('match.dragons', {}), '${dragons.filter(it.team == stats.blue).len} – ${dragons.filter(it.team == stats.red).len}', if soul_team != 0 {
		tr.t('match.soul', {
			'name': if tr.has('match.soul_name.${soul_name}') {
				tr.t('match.soul_name.${soul_name}', {})
			} else {
				soul_name
			}
		})
	} else {
		''
	}, false}
	if baron := first_of(objs, .baron) {
		swing := stats.lead_change(lead, baron.ms, 3) * if baron.team == stats.blue {
			1
		} else {
			-1
		}
		tiles << render.FactTile{tr.t('match.baron', {}), clock(baron.ms), tr.t('match.after_baron', {
			'gold': signed_k(swing, tr)
		}), false}
	} else {
		tiles << render.FactTile{tr.t('match.baron', {}), '—', tr.t('match.no_baron', {}), false}
	}
	score := stats.score_of(m, me)
	tiles << render.FactTile{tr.t('match.impact', {}), '${tr.percent(score.kp, 0)} KP', tr.t('match.kp_of', {
		'involved': score.involved.str()
		'kills':    score.kills.str()
	}), true}
	return render.MatchTimeline{
		tabs:        tabs
		lead_label:  tr.t('match.lead', {})
		max_label:   if lead.len > 1 {
			tr.t('match.max_lead', {
				'gold':   signed_k(lead[max_i], tr)
				'minute': max_i.str()
			})
		} else {
			''
		}
		lead:        lead
		minute_mark: '{n}′'
		marks_label: tr.t('match.objectives', {})
		marks:       marks
		legend:      tr.t('match.legend', {})
		tiles:       tiles
	}
}

fn first_of(objs []stats.Objective, kind stats.ObjectiveKind) ?stats.Objective {
	for o in objs {
		if o.kind == kind {
			return o
		}
	}
	return none
}

// signed_k writes gold short with its sign: +6.8k, -450.
fn signed_k(n int, tr i18n.Translator) string {
	sign := if n > 0 {
		'+'
	} else if n < 0 {
		'-'
	} else {
		''
	}
	v := math.abs(n)
	return if v >= 1000 { '${sign}${tr.decimal(f64(v) / 1000, 1)}k' } else { '${sign}${v}' }
}
