module commands

import i18n
import json2
import math
import obs
import render
import riot
import stats
import store
import time
import veyfert
import veyfert.discord

// /compare (#39): two players side by side over their latest ranked games. Page 1 has five
// mirrored bars and the head-to-head panel; page 2 their top champions, roles and last games
// together. Head-to-head also counts the games tracking stored (#77). It shows only when both
// accounts are linked and both owners turned it on in /privacy; otherwise the panel says it is
// unavailable.

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'compare', description: 'Compare two players')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('compare')]
pub struct CompareCommand {
	app &App
mut:
	other      ?string       @[veyfert.Desc: 'The Riot ID to compare with, like Name#TAG'; veyfert.MaxLength: 64]
	other_user ?discord.User @[veyfert.Desc: 'Someone with a linked account to compare with']
	riot_id    ?string       @[veyfert.Desc: 'A Riot ID to compare with you, or with the other player'; veyfert.MaxLength: 64]
	user       ?discord.User @[veyfert.Desc: 'Someone with a linked account to compare with you, or with the other player']
	region     ?Region       @[veyfert.Desc: 'The server of the Riot IDs typed; the server default when left out']
	cd         Cooldown
}

// How many recent ranked games of each player /compare reads.
const compare_games = 20

struct CompareArgs {
	a ProfileArgs
	b ProfileArgs
}

fn (c CompareCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	x, y := compare_picks(c.riot_id, c.user, c.other, c.other_user) or {
		return UserError{
			key: 'compare.need_other'
		}
	}
	ta := app.profile_target(x.riot_id, c.region, x.user, info)!
	tb := app.profile_target(y.riot_id, c.region, y.user, info)!
	caller := info.user_id
	app.deferred(mut ctx, 'compare', false, fn [app, ta, tb, caller] (tr i18n.Translator) !veyfert.MessageOptions {
		a := app.resolve_target(ta)!
		b := app.resolve_target(tb)!
		if a.puuid == b.puuid {
			return UserError{
				key: 'compare.same'
			}
		}
		args := json2.encode(CompareArgs{a, b})
		return app.page_message('compare', args, caller, 0, app.compare_page(args, 0, false,
			tr)!, tr)!
	})!
}

// ComparePick is how one side was given; neither field is the caller's linked account.
struct ComparePick {
	riot_id ?string
	user    ?discord.User
}

// compare_picks are the two sides. One player alone, in any option, is compared with the caller;
// two are compared with each other. It is none when nobody was given.
fn compare_picks(riot_id ?string, user ?discord.User, other ?string, other_user ?discord.User) ?(ComparePick, ComparePick) {
	given := [ComparePick{ riot_id: riot_id }, ComparePick{ user: user },
		ComparePick{ riot_id: other }, ComparePick{ user: other_user }].filter(it.riot_id != none
		|| it.user != none)
	if given.len == 0 {
		return none
	}
	if given.len == 1 {
		return ComparePick{}, given[0]
	}
	return given[0], given.last()
}

// ComparePlayer is one side: their recent ranked games and their rank.
struct ComparePlayer {
	args  ProfileArgs
	games []stats.Game
	entry ?riot.LeagueEntry
}

fn (a &App) compare_player(mut rc riot.Client, args ProfileArgs, fresh bool) !ComparePlayer {
	p := region_of(args.platform) or { return error('compare: bad platform ${args.platform}') }
	if fresh {
		rc.forget_player(p, args.puuid, args.game_name, args.tag_line)
	}
	ids := rc.match_ids(p, args.puuid, count: compare_games, kind: 'ranked')!
	matches, _ := rc.matches_by_id(ids, matches_at_once)
	entries := rc.league_entries(p, args.puuid)!
	mut entry := ?riot.LeagueEntry(none)
	for q in ['RANKED_FLEX_SR', 'RANKED_SOLO_5x5'] {
		for e in entries {
			if e.queue_type == q {
				entry = e
			}
		}
	}
	return ComparePlayer{
		args:  args
		games: stats.games_of(args.puuid, matches)
		entry: entry
	}
}

// h2h_allowed: both accounts linked, and both owners agreed in /privacy.
fn (a &App) h2h_allowed(x string, y string) bool {
	mut accounts := a.accounts
	for puuid in [x, y] {
		owner := accounts.owner(puuid) or { return false }
		if owner == 0 || !(accounts.head_to_head(owner) or { false }) {
			return false
		}
	}
	return true
}

// compare_meetings are the games both accounts were in: the ones tracking stored over the last
// year, in any queue (#77), and any of their latest ranked games it did not see.
fn (a &App) compare_meetings(args CompareArgs, x []stats.Game, y []stats.Game) []stats.Meeting {
	mut ms := a.matches
	rows := ms.shared([args.a.puuid, args.b.puuid], time.now().add(-rivalry_for), rivalry_rows) or {
		a.log.warn('shared games unavailable', obs.err_fields(err))
		[]store.PlayedGame{}
	}
	return stats.meetings(with_stored(args.a.puuid, x, rows), with_stored(args.b.puuid, y, rows))
}

// with_stored adds a player's stored games to their latest ones, each once.
fn with_stored(puuid string, latest []stats.Game, rows []store.PlayedGame) []stats.Game {
	mut seen := map[string]bool{}
	for g in latest {
		seen[g.match_id] = true
	}
	mut out := latest.clone()
	for r in rows {
		if r.player.puuid == puuid && !seen[r.game.match_id] {
			out << game_of(r)
		}
	}
	return out
}

// compare_stat makes one bar row. Win rate fills by its value; the others relative to the
// larger of the two.
fn compare_stat(label string, x f64, y f64, shown_x string, shown_y string, raw bool) render.CompareStat {
	top := math.max(x, y)
	fx, fy := if raw {
		x, y
	} else if top > 0 {
		0.85 * x / top, 0.85 * y / top
	} else {
		0.0, 0.0
	}
	return render.CompareStat{
		label:  label
		a:      shown_x
		b:      shown_y
		fill_a: fx
		fill_b: fy
		lead:   if x > y {
			0
		} else if y > x {
			1
		} else {
			-1
		}
	}
}

fn compare_stats(x stats.Totals, y stats.Totals, tr i18n.Translator) []render.CompareStat {
	if x.games == 0 && y.games == 0 {
		return []
	}
	return [
		compare_stat(tr.t('compare.winrate', {}), x.winrate(), y.winrate(), tr.percent(x.winrate(),
			0), tr.percent(y.winrate(), 0), true),
		compare_stat('KDA', x.kda(), y.kda(), tr.decimal(x.kda(), 1), tr.decimal(y.kda(),
			1), false),
		compare_stat(tr.t('compare.cs', {}), x.per_min(x.cs), y.per_min(y.cs), tr.decimal(x.per_min(x.cs),
			1), tr.decimal(y.per_min(y.cs), 1), false),
		compare_stat(tr.t('compare.vision', {}), x.per_min(x.vision), y.per_min(y.vision),
			tr.decimal(x.per_min(x.vision), 1), tr.decimal(y.per_min(y.vision), 1), false),
		compare_stat(tr.t('compare.damage', {}), x.per_min(x.damage), y.per_min(y.damage),
			tr.int(i64(x.per_min(x.damage))), tr.int(i64(y.per_min(y.damage))), false),
	]
}

// compare_ago: "yesterday" and hours like /history, then "3 days ago", "1 month ago".
fn compare_ago(dur time.Duration, tr i18n.Translator) string {
	return if dur < 48 * time.hour { history_ago(dur, tr) } else { long_ago(dur, tr) }
}

fn compare_rank(e ?riot.LeagueEntry, tr i18n.Translator) string {
	entry := e or { return tr.t('profile.unranked', {}) }
	return '${rank_name(entry.tier, entry.rank, tr)} · ${tr.int(entry.league_points)} LP'
}

// compare_roles picks the three positions with the most games between both players, then the
// rest as "others".
fn compare_roles(x []stats.Game, y []stats.Game, tr i18n.Translator) []render.CompareRole {
	sx := stats.role_shares(x)
	sy := stats.role_shares(y)
	mut keys := ['TOP', 'JUNGLE', 'MIDDLE', 'BOTTOM', 'UTILITY']
	keys.sort_with_compare(fn [sx, sy] (a &string, b &string) int {
		ta := (sx[*a] or { 0.0 }) + (sy[*a] or { 0.0 })
		tb := (sx[*b] or { 0.0 }) + (sy[*b] or { 0.0 })
		return if ta > tb {
			-1
		} else if ta < tb {
			1
		} else {
			0
		}
	})
	mut out := []render.CompareRole{}
	mut rest_x := 1.0
	mut rest_y := 1.0
	for k in keys[..3] {
		vx := sx[k] or { 0.0 }
		vy := sy[k] or { 0.0 }
		rest_x -= vx
		rest_y -= vy
		out << render.CompareRole{
			label: tr.t('role.${k}', {})
			a:     vx
			b:     vy
			a_pct: tr.percent(vx, 0)
			b_pct: tr.percent(vy, 0)
		}
	}
	ox := if x.len == 0 { 0.0 } else { math.max(0.0, rest_x) }
	oy := if y.len == 0 { 0.0 } else { math.max(0.0, rest_y) }
	out << render.CompareRole{
		label: tr.t('compare.others', {})
		a:     ox
		b:     oy
		a_pct: tr.percent(ox, 0)
		b_pct: tr.percent(oy, 0)
	}
	return out
}

fn (a &App) compare_page(raw string, page int, fresh bool, tr i18n.Translator) !Page {
	args := json2.decode[CompareArgs](raw)!
	mut rc := a.riot_client()!
	x := a.compare_player(mut rc, args.a, fresh)!
	y := a.compare_player(mut rc, args.b, fresh)!
	look := a.static_look(tr)
	splash := fn [look] (games []stats.Game) string {
		lines := stats.champion_lines(games)
		return if lines.len > 0 { look.splash(lines[0].champion) } else { '' }
	}
	id_x := shown_id(args.a.game_name, args.a.tag_line)
	id_y := shown_id(args.b.game_name, args.b.tag_line)
	region := if pa := region_of(args.a.platform) { pa.short() } else { args.a.platform }
	tabs := render.CompareTabs{
		command: card_command('compare', tr)
		labels:  [tr.t('compare.tab.stats', {}), tr.t('compare.tab.champions', {})]
		trace:   tr.t('compare.trace', {
			'games':  compare_games.str()
			'region': region
		})
		left:    render.CompareSide{
			name:   args.a.game_name
			rank:   compare_rank(x.entry, tr)
			splash: splash(x.games)
		}
		right:   render.CompareSide{
			name:   args.b.game_name
			rank:   compare_rank(y.entry, tr)
			splash: splash(y.games)
		}
	}
	allowed := a.h2h_allowed(args.a.puuid, args.b.puuid)
	met := if allowed {
		a.compare_meetings(args, x.games, y.games)
	} else {
		[]stats.Meeting{}
	}
	h := stats.head_to_head(met)
	together := met.filter(it.together)
	mut record := ''
	if allowed && together.len > 0 {
		record = tr.t('profile.record', {
			'wins':   tr.int(h.together.wins)
			'losses': tr.int(h.together.losses)
		})
	}
	tx := stats.totals(x.games)
	ty := stats.totals(y.games)
	r := a.card_renderer()!
	image := if page == 1 {
		top := fn [look, tr] (games []stats.Game) []render.CompareChampion {
			return stats.champion_lines(games)#[..3].map(render.CompareChampion{
				square: look.square(it.champion)
				rate:   tr.percent(it.winrate(), 0)
				good:   it.winrate() >= 0.55
				games:  tr.p('compare.games', it.games, {})
			})
		}
		now := time.now()
		render.CompareChampions{
			tabs:           tabs
			top_label:      tr.t('compare.top', {})
			left:           top(x.games)
			right:          top(y.games)
			roles_label:    tr.t('compare.roles', {})
			roles:          compare_roles(x.games, y.games, tr)
			together_label: tr.t('compare.together_games', {})
			record:         record
			record_good:    h.together.wins >= h.together.losses
			games:          if allowed {
				together#[..3].map(render.CompareGame{
					win:      it.a.win
					result:   game_result(it.a, tr)
					square_a: look.square(it.a.champion)
					square_b: look.square(it.b.champion)
					meta:     '${queue_name(it.a.queue, tr)} · ${compare_ago(now - it.a.ended, tr)}'
				})
			} else {
				[]render.CompareGame{}
			}
			note:           if allowed {
				tr.t('compare.none_together', {
					'games': compare_games.str()
				})
			} else {
				tr.t('compare.h2h_off', {})
			}
		}.render(r)!
	} else {
		render.CompareStats{
			tabs:  tabs
			vs:    tr.t('compare.vs', {})
			stats: compare_stats(tx, ty, tr)
			h2h:   render.HeadToHeadView{
				available:     allowed
				note:          tr.t('compare.h2h_off', {})
				against_label: tr.t('compare.against', {})
				against:       '${h.a_wins} – ${h.b_wins}'
				against_sub:   tr.p('compare.met', h.a_wins + h.b_wins, {})
				together_lbl:  tr.t('compare.together', {})
				together:      if together.len > 0 {
					tr.t('profile.record', {
						'wins':   tr.int(h.together.wins)
						'losses': tr.int(h.together.losses)
					})
				} else {
					'—'
				}
				together_sub:  tr.p('compare.games', together.len, {})
				together_good: together.len > 0 && h.together.wins >= h.together.losses
			}
		}.render(r)!
	}
	return Page{
		image:   image
		alt:     tr.t('compare.alt', {
			'a': id_x
			'b': id_y
		})
		summary: tr.t('compare.summary', {
			'a':  id_x
			'b':  id_y
			'wa': tr.percent(tx.winrate(), 0)
			'wb': tr.percent(ty.winrate(), 0)
			'na': tx.games.str()
			'nb': ty.games.str()
		})
		labels:  tabs.labels
	}
}
