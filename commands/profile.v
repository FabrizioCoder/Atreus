module commands

import i18n
import input
import json2
import math
import obs
import os
import render
import riot
import staticdata
import stats
import store
import time
import veyfert
import veyfert.discord

// /profile (#29): level, rank, mastery and recent form on page 1, both queues and the LP graph
// on page 2, the champion table on page 3. Pages come from the same data, cached by the Riot
// client, so turning pages costs no new Riot calls.

// How many recent games feed the form strip, the role and the champion table.
const profile_games = 20

// matches_at_once is how many matches a command reads side by side (#63). Each takes a rate
// limit slot like any call; five keeps one command from flooding a region's window.
const matches_at_once = 5
const profile_form = 10
const profile_table = 7
const profile_graph_days = 30
const profile_pages = ['summary', 'ranked', 'champions']

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'profile', description: "A player's rank, champions and recent form")]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('profile')]
pub struct Profile {
	app &App
mut:
	riot_id ?string       @[veyfert.Desc: 'Riot ID, like Name#TAG; your linked account when left out'; veyfert.MaxLength: 64]
	region  ?Region       @[veyfert.Desc: 'The account server; the server default when left out']
	user    ?discord.User @[veyfert.Desc: 'Someone with a linked account']
	cd      Cooldown
}

// ProfileArgs is what the pages need to load a player again: it travels in the page state.
struct ProfileArgs {
	platform  string
	game_name string
	tag_line  string
	puuid     string
}

fn (c Profile) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	t := app.profile_target(c.riot_id, c.region, c.user, info)!
	caller := info.user_id
	app.deferred(mut ctx, 'profile', false, fn [app, t, caller] (tr i18n.Translator) !veyfert.MessageOptions {
		args := json2.encode(app.resolve_target(t)!)
		p := app.profile_page(args, 0, false, tr)!
		return app.page_message('profile', args, caller, 0, p, tr)!
	})!
}

// profile_target: a Riot ID wins, then the user picked, then the caller's own account.
fn (a &App) profile_target(typed ?string, r ?Region, user ?discord.User, info InteractionInfo) !Target {
	if typed == none {
		if u := user {
			mut accounts := a.accounts
			theirs := accounts.accounts(u.id.value)!
			if theirs.len == 0 {
				return UserError{
					key:  'profile.user_none'
					args: {
						'name': input.escape_markdown(u.global_name or { u.username })
					}
				}
			}
			return Target{
				platform:  region_of(theirs[0].platform) or { riot.Platform.na1 }
				game_name: theirs[0].game_name
				tag_line:  theirs[0].tag_line
				puuid:     theirs[0].puuid
			}
		}
	}
	return a.target_of(typed, r, info)!
}

// resolve_target finds the PUUID of a typed Riot ID. An unknown one is a user error with what
// to check, never an image.
fn (a &App) resolve_target(t Target) !ProfileArgs {
	if t.puuid != '' {
		return ProfileArgs{
			platform:  t.platform.str()
			game_name: t.game_name
			tag_line:  t.tag_line
			puuid:     t.puuid
		}
	}
	mut rc := a.riot_client()!
	acc := rc.account_by_riot_id(t.platform, t.game_name, t.tag_line) or {
		if riot.is_not_found(err) {
			return UserError{
				key:  'profile.not_found'
				args: {
					'riot_id': shown_id(t.game_name, t.tag_line)
					'region':  t.platform.short()
				}
			}
		}
		return err
	}
	return ProfileArgs{
		platform:  t.platform.str()
		game_name: acc.game_name
		tag_line:  acc.tag_line
		puuid:     acc.puuid
	}
}

// ProfileData is everything the three pages draw.
struct ProfileData {
	args     ProfileArgs
	platform riot.Platform
	summoner riot.Summoner
	solo     ?riot.LeagueEntry
	flex     ?riot.LeagueEntry
	mastery  []riot.Mastery // most points first
	games    []stats.Game   // newest first
	in_game  bool
	history  []store.LpSnapshot // Solo/Duo, oldest first
	tracked  bool               // a server follows the account, so its history is being recorded
}

fn (a &App) profile_data(args ProfileArgs, fresh bool) !ProfileData {
	p := region_of(args.platform) or { return error('profile: bad platform ${args.platform}') }
	mut rc := a.riot_client()!
	if fresh {
		rc.forget_player(p, args.puuid, args.game_name, args.tag_line)
	}
	sum := rc.summoner(p, args.puuid) or {
		if riot.is_not_found(err) {
			return UserError{
				key:  'profile.no_summoner'
				args: {
					'riot_id': shown_id(args.game_name, args.tag_line)
					'region':  p.short()
				}
			}
		}
		return err
	}
	entries := rc.league_entries(p, args.puuid)!
	mut solo := ?riot.LeagueEntry(none)
	mut flex := ?riot.LeagueEntry(none)
	for e in entries {
		if e.queue_type == riot.queue_solo {
			solo = e
		} else if e.queue_type == riot.queue_flex {
			flex = e
		}
	}
	mastery := rc.mastery_top(p, args.puuid, 30)!
	ids := rc.match_ids(p, args.puuid, count: profile_games)!
	// One lost match costs one game of the form strip, not the whole card.
	matches, lost := rc.matches_by_id(ids, matches_at_once)
	if lost > 0 {
		a.log.warn('profile: matches unavailable', {
			'lost': json2.Any(lost)
		})
	}
	// Live status is a bonus: when spectator fails the card still shows.
	_, in_game := rc.active_game(p, args.puuid) or { riot.CurrentGame{}, false }
	mut snaps := a.snapshots
	history := snaps.history(args.puuid, riot.queue_solo, time.now().add(-profile_graph_days * 24 * time.hour)) or {
		a.log.warn('profile: LP history unavailable', obs.err_fields(err))
		[]store.LpSnapshot{}
	}
	mut reg := a.tracking
	_, tracked := reg.account(args.puuid) or { store.TrackedAccount{}, false }
	return ProfileData{
		args:     args
		platform: p
		summoner: sum
		solo:     solo
		flex:     flex
		mastery:  mastery
		games:    stats.games_of(args.puuid, matches)
		in_game:  in_game
		history:  history
		tracked:  tracked
	}
}

// profile_page renders one page; registered with app.paged so the controls work.
fn (a &App) profile_page(raw string, page int, fresh bool, tr i18n.Translator) !Page {
	args := json2.decode[ProfileArgs](raw)!
	d := a.profile_data(args, fresh)!
	r := a.card_renderer()!
	look := a.static_look(tr)
	labels := profile_pages.map(tr.t('profile.tab.${it}', {}))
	riot_id := '${args.game_name}#${args.tag_line}'
	lines := stats.champion_lines(d.games)
	tabs := render.ProfileTabs{
		command: card_command('profile', tr)
		labels:  labels
		meta:    tr.t('profile.meta', {
			'region': d.platform.short()
			'patch':  look.patch_label()
		})
		trace:   tr.t('profile.trace', {
			'riot_id': riot_id
			'time':    '${time.utc().custom_format('HH:mm')} UTC'
		})
		splash:  look.splash(profile_splash(d, lines))
	}
	img := match page {
		1 { a.profile_ranked(d, tabs, look, tr).render(r)! }
		2 { a.profile_champions(d, lines, tabs, look, tr).render(r)! }
		else { a.profile_summary(d, tabs, look, tr).render(r)! }
	}
	return Page{
		image:   img
		alt:     tr.t('profile.alt', {
			'riot_id': riot_id
			'page':    labels[if page in [1, 2] { page } else { 0 }]
		})
		summary: profile_summary_line(d, tr)
		labels:  labels
	}
}

// The splash is the champion played most lately, or the one with the most mastery.
fn profile_splash(d ProfileData, lines []stats.ChampionLine) int {
	if lines.len > 0 {
		return lines[0].champion
	}
	return if d.mastery.len > 0 { d.mastery[0].champion_id } else { 0 }
}

fn profile_summary_line(d ProfileData, tr i18n.Translator) string {
	rank := if e := d.solo {
		tr.t('profile.summary_rank', {
			'rank':    rank_name(e.tier, e.rank, tr)
			'lp':      tr.int(e.league_points)
			'winrate': tr.percent(stats.Record{e.wins, e.losses}.rate(), 1)
		})
	} else {
		tr.t('profile.unranked', {})
	}
	return tr.t('profile.summary', {
		'riot_id': shown_id(d.args.game_name, d.args.tag_line)
		'region':  d.platform.short()
		'level':   tr.int(d.summoner.summoner_level)
		'rank':    rank
	})
}

fn (a &App) profile_summary(d ProfileData, tabs render.ProfileTabs, look StaticLook, tr i18n.Translator) render.ProfileSummary {
	results := stats.form(d.games, profile_form)
	rec := stats.record(results)
	run := stats.streak(results)
	mut mastery := []render.ChampionStat{}
	for m in d.mastery {
		if mastery.len == 3 {
			break
		}
		mastery << render.ChampionStat{
			name:   look.champion_name(m.champion_id, '')
			square: look.square(m.champion_id)
			points: compact(m.champion_points, tr)
		}
	}
	return render.ProfileSummary{
		tabs:          tabs
		icon:          a.profile_icon(d.summoner.profile_icon_id)
		level:         tr.t('profile.level', {
			'level': d.summoner.summoner_level.str()
		})
		name:          d.args.game_name
		tag:           '#${d.args.tag_line}'
		sub:           profile_sub(d, tr)
		rank:          rank_view(d.solo, 'queue.solo', look, tr)
		mastery_label: tr.t('profile.mastery', {})
		mastery:       mastery
		form_label:    tr.p('profile.form', results.len, {})
		form:          results
		form_record:   if results.len == 0 {
			''
		} else {
			tr.t('profile.record_short', {
				'wins':   rec.wins.str()
				'losses': rec.losses.str()
			})
		}
		form_streak:   if run.count >= 2 {
			tr.p(if run.win { 'profile.streak_win' } else { 'profile.streak_loss' },
				run.count, {})
		} else {
			''
		}
		no_games:      tr.t('profile.no_games', {})
	}
}

// profile_sub: main role and when the last game ended, or that a game is on now.
fn profile_sub(d ProfileData, tr i18n.Translator) string {
	mut parts := []string{}
	role := stats.main_role(d.games)
	if role != '' {
		parts << tr.t('role.${role}', {})
	}
	if d.in_game {
		parts << tr.t('profile.in_game', {})
	} else if d.games.len > 0 {
		parts << tr.t('profile.last_game', {
			'ago': ago(time.now() - d.games[0].ended, tr)
		})
	}
	return parts.join(' · ')
}

// ago is a short duration: 5 min, 2 h, 3 d.
fn ago(dur time.Duration, tr i18n.Translator) string {
	if dur < time.hour {
		return tr.t('time.minutes_short', {
			'n': math.max(1, int(dur / time.minute)).str()
		})
	}
	if dur < 24 * time.hour {
		return tr.t('time.hours_short', {
			'n': int(dur / time.hour).str()
		})
	}
	return tr.t('time.days_short', {
		'n': int(dur / (24 * time.hour)).str()
	})
}

// compact writes mastery points short: 950, 412k, 1.2M.
fn compact(n i64, tr i18n.Translator) string {
	if n >= 1_000_000 {
		return tr.decimal(f64(n) / 1_000_000, 1) + 'M'
	}
	if n >= 1000 {
		return '${n / 1000}k'
	}
	return n.str()
}

// rank_name is 'Esmeralda II', or 'Maestro' for tiers without divisions.
fn rank_name(tier string, division string, tr i18n.Translator) string {
	name := tr.t('tier.${tier.to_upper()}', {})
	return if stats.is_apex(tier) || division == '' { name } else { '${name} ${division}' }
}

fn rank_view(e ?riot.LeagueEntry, queue_key string, look StaticLook, tr i18n.Translator) render.RankView {
	queue := tr.t(queue_key, {})
	entry := e or {
		return render.RankView{
			queue:    queue
			tier:     tr.t('profile.unranked', {})
			unranked: true
		}
	}
	rec := stats.Record{entry.wins, entry.losses}
	return render.RankView{
		queue:   queue
		tier:    rank_name(entry.tier, entry.rank, tr)
		lp:      tr.int(entry.league_points)
		lp_unit: 'LP'
		record:  tr.t('profile.record', {
			'wins':   tr.int(entry.wins)
			'losses': tr.int(entry.losses)
		})
		winrate: tr.percent(rec.rate(), 1)
		wins:    entry.wins
		losses:  entry.losses
		emblem:  look.emblem(entry.tier)
	}
}

fn (a &App) profile_ranked(d ProfileData, tabs render.ProfileTabs, look StaticLook, tr i18n.Translator) render.ProfileRanked {
	riot_id := '${d.args.game_name}#${d.args.tag_line}'
	return render.ProfileRanked{
		tabs:          render.ProfileTabs{
			...tabs
			trace: tr.t('profile.trace_lp', {
				'riot_id': riot_id
			})
		}
		solo:          rank_view(d.solo, 'queue.solo', look, tr)
		flex:          rank_view(d.flex, 'queue.flex', look, tr)
		graph_label:   tr.t('profile.graph', {
			'queue': tr.t('queue.solo', {})
			'days':  profile_graph_days.str()
		})
		graph:         lp_graph(d.history, d.solo, d.tracked, tr)
		seasons_label: tr.t('profile.seasons', {})
		// Riot does not publish past splits and Atreus has recorded none yet: the row is hidden.
		seasons:       []
	}
}

// lp_graph draws the recorded snapshots and the standing now. With fewer than two points it
// says what the history needs instead.
fn lp_graph(history []store.LpSnapshot, now ?riot.LeagueEntry, tracked bool, tr i18n.Translator) render.LpGraph {
	mut points := []f64{}
	mut standings := []store.LpSnapshot{}
	for s in history {
		v := stats.ladder_value(s.tier, s.division, s.lp) or { continue }
		points << v
		standings << s
	}
	if e := now {
		if v := stats.ladder_value(e.tier, e.rank, e.league_points) {
			if points.len == 0 || points.last() != v {
				points << v
				standings << store.LpSnapshot{
					tier:     e.tier
					division: e.rank
					lp:       e.league_points
				}
			}
		}
	}
	if points.len < 2 {
		return render.LpGraph{
			empty: tr.t(if tracked { 'graph.empty_tracked' } else { 'profile.graph_empty' }, {})
		}
	}
	mut lo := points[0]
	mut hi := points[0]
	mut peak := 0
	for i, v in points {
		lo = math.min(lo, v)
		hi = math.max(hi, v)
		if v >= points[peak] {
			peak = i
		}
	}
	guides := stats.floors(lo, hi, 4).map(render.Guide{
		value: it.value
		label: tr.t('tier.short.${it.tier}', {}) + if it.division > 0 {
			it.division.str()
		} else {
			''
		}
	})
	best := standings[peak]
	return render.LpGraph{
		values: points
		guides: guides
		peak:   tr.t('profile.peak', {
			'rank': rank_name(best.tier, best.division, tr)
			'lp':   tr.int(best.lp)
		})
	}
}

fn (a &App) profile_champions(d ProfileData, lines []stats.ChampionLine, tabs render.ProfileTabs, look StaticLook, tr i18n.Translator) render.ProfileChampions {
	mut mastery := map[int]riot.Mastery{}
	for m in d.mastery {
		mastery[m.champion_id] = m
	}
	mut rows := []render.ChampionStat{}
	for i, c in lines {
		if i == profile_table {
			break
		}
		m := mastery[c.champion] or { riot.Mastery{} }
		rows << render.ChampionStat{
			name:     look.champion_name(c.champion, c.name)
			square:   look.square(c.champion)
			games:    c.games.str()
			winrate:  c.winrate()
			wr_label: tr.percent(c.winrate(), 0)
			kda:      tr.decimal(c.kda(), 1)
			cs_min:   tr.decimal(c.cs_per_min(), 1)
			mastery:  if m.champion_level > 0 { 'M${m.champion_level}' } else { '–' }
			points:   if m.champion_points > 0 { compact(m.champion_points, tr) } else { '' }
			main:     i == 0 && c.games >= 3
		}
	}
	return render.ProfileChampions{
		tabs:    render.ProfileTabs{
			...tabs
			trace: tr.p('profile.trace_champions', d.games.len, {
				'riot_id': '${d.args.game_name}#${d.args.tag_line}'
			})
		}
		headers: ['champion', 'games', 'winrate', 'kda', 'cs', 'mastery'].map(tr.t('profile.col.${it}',
			{}))
		main:    tr.t('profile.main', {})
		rows:    rows
		empty:   tr.t('profile.no_games', {})
	}
}

// StaticLook finds the Data Dragon pictures and names a card needs; with no synced store every
// picture is '' (a blank tile) and names fall back to Riot's internal ones.
struct StaticLook {
	store    ?&staticdata.Store
	patch    string
	data     ?&staticdata.Data
	augments ?&staticdata.Augments // Arena only: see arena_look
}

fn (a &App) static_look(tr i18n.Translator) StaticLook {
	icons := a.icons or { return StaticLook{} }
	mut st := icons.store
	patch := st.current() or { return StaticLook{} }
	data := st.data(patch, staticdata.locale_for(tr.locale.tag)) or {
		a.log.warn('static data unavailable', obs.err_fields(err))
		return StaticLook{
			store: st
			patch: patch
		}
	}
	return StaticLook{
		store: st
		patch: patch
		data:  data
	}
}

// arena_look is static_look with the augments, which no other card needs.
fn (a &App) arena_look(tr i18n.Translator) StaticLook {
	look := a.static_look(tr)
	mut st := look.store or { return look }
	augments := st.augments(staticdata.locale_for(tr.locale.tag)) or {
		a.log.warn('augments unavailable', obs.err_fields(err))
		return look
	}
	return StaticLook{
		...look
		augments: augments
	}
}

// augment is blank, without a name, when the list does not have it.
fn (l StaticLook) augment(id int) render.AugmentTile {
	st := l.store or { return render.AugmentTile{} }
	list := l.augments or { return render.AugmentTile{} }
	a := list.get(id) or { return render.AugmentTile{} }
	return render.AugmentTile{
		icon:  existing_file(st.augment_icon(a))
		name:  a.name
		grade: match a.rarity() {
			.silver { .silver }
			.gold { .gold }
			.prismatic { .prismatic }
			.other { .other }
		}
	}
}

fn (l StaticLook) patch_label() string {
	parts := l.patch.split('.')
	return if parts.len >= 2 { '${parts[0]}.${parts[1]}' } else { l.patch }
}

fn (l StaticLook) champion(id int) ?staticdata.Champion {
	d := l.data?
	return d.champion(id)
}

fn (l StaticLook) champion_name(id int, fallback string) string {
	c := l.champion(id) or { return if fallback != '' { fallback } else { '#${id}' } }
	return c.name
}

fn (l StaticLook) square(id int) string {
	st := l.store or { return '' }
	c := l.champion(id) or { return '' }
	return existing_file(st.champion_square(l.patch, c))
}

fn (l StaticLook) splash(id int) string {
	st := l.store or { return '' }
	c := l.champion(id) or { return '' }
	return existing_file(st.splash(c, 0))
}

fn (l StaticLook) emblem(tier string) string {
	st := l.store or { return '' }
	return existing_file(st.emblem(tier))
}

fn existing_file(path string) string {
	return if os.exists(path) { os.real_path(path) } else { '' }
}
