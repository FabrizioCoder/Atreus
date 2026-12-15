module commands

import i18n
import input
import render
import stats
import store
import time
import tracking

// Server moments (#77): when two or more members of a server are in one game, the `moment`
// feed posts it once: who beat whom, who carried whom, and their record. Only members the
// server follows with /track, with a linked account and head-to-head turned on in /privacy,
// appear. It reads the games tracking stored, so Riot is asked nothing.

const rivalry_for = store.retention_matches_days * 24 * time.hour // how far back a record goes
const rivalry_rows = 5000 // rows read for one

// Member is someone who may appear in a server's moments, with the accounts it follows.
struct Member {
	key  string
	name string
mut:
	puuids []string
}

// Consent is what someone turns on in /privacy to appear next to others.
enum Consent {
	head_to_head // games against and with others: /compare, moments, the pair of the week
	duo          // suggested to others by /duo (#78)
}

fn (a &App) consents(user u64, c Consent) !bool {
	mut acc := a.accounts
	return match c {
		.head_to_head { acc.head_to_head(user)! }
		.duo { acc.duo_visible(user)! }
	}
}

// rivals are a server's members who may appear with others, in the order it follows them.
fn (a &App) rivals(guild_id u64) ![]Member {
	return a.agreed(guild_id, .head_to_head)!
}

// agreed are the members with a linked account that a server follows and who gave a consent.
fn (a &App) agreed(guild_id u64, c Consent) ![]Member {
	mut reg := a.tracking
	mut acc := a.accounts
	accounts := reg.guild_tracked(guild_id)!
	people := a.panel_people(accounts)
	mut out := []Member{}
	mut at := map[string]int{} // person → index in out, -1 without consent
	for t in accounts {
		p := people[t.puuid] or { continue }
		if !p.member {
			continue
		}
		if p.key !in at {
			if a.consents(acc.owner(t.puuid)!, c)! {
				at[p.key] = out.len
				out << Member{
					key:  p.key
					name: p.name
				}
			} else {
				at[p.key] = -1
			}
		}
		if at[p.key] >= 0 {
			out[at[p.key]].puuids << t.puuid
		}
	}
	return out
}

// game_of is a stored row as the games the statistics read.
fn game_of(g store.PlayedGame) stats.Game {
	return stats.Game{
		match_id: g.game.match_id
		queue:    g.game.queue_id
		ended:    g.game.game_end()
		minutes:  f64(g.game.duration_s) / 60.0
		seconds:  g.game.duration_s
		champion: g.player.champion_id
		position: g.player.position
		win:      g.player.win
		kills:    g.player.kills
		deaths:   g.player.deaths
		assists:  g.player.assists
		cs:       g.player.cs
		team:     g.player.team_id
		vision:   g.player.vision
		damage:   g.player.damage
	}
}

// shared_games are the games in which at least two of these people met, for each of them.
fn (a &App) shared_games(people []Member, since time.Time) ![]stats.RivalGames {
	mut puuids := []string{}
	for p in people {
		puuids << p.puuids
	}
	mut ms := a.matches
	rows := ms.shared(puuids, since, rivalry_rows)!
	mut out := []stats.RivalGames{}
	for p in people {
		out << stats.RivalGames{
			key:   p.key
			name:  p.name
			games: rows.filter(it.player.puuid in p.puuids).map(game_of(it))
		}
	}
	return out
}

// week_start is Monday 00:00 UTC, as the weekly recap counts.
fn week_start(t time.Time) time.Time {
	return utc_midnight(t).add_days(1 - t.day_of_week())
}

// name_list is 'Ana, Beto y Caro', each name bold and safe to post.
fn name_list(people []stats.Rival, tr i18n.Translator) string {
	names := people.map('**${input.escape_markdown(it.name)}**')
	if names.len < 2 {
		return names.join('')
	}
	return tr.t('moment.and', {
		'names': names[..names.len - 1].join(', ')
		'last':  names.last()
	})
}

struct MomentPost {
	card    render.MomentCard
	summary string
}

// moment_post reads a match for a server; none when fewer than two of its members met in it.
fn (a &App) moment_post(guild_id u64, match_id string, tr i18n.Translator) !(MomentPost, bool) {
	mut ms := a.matches
	rows := ms.of_match(match_id)!
	if rows.len < 2 {
		return MomentPost{}, false
	}
	mut present := []Member{}
	mut players := []stats.Rival{}
	for p in a.rivals(guild_id)! {
		row := rows.filter(it.player.puuid in p.puuids)[0] or { continue }
		present << p
		players << stats.Rival{
			key:  p.key
			name: p.name
			game: game_of(row)
		}
	}
	m := stats.moment(players) or { return MomentPost{}, false }
	ended := rows[0].game.game_end()
	// The record as of this game: a job that runs late does not count the games after it.
	history := a.shared_games(present, ended.add(-rivalry_for))!
	look := a.static_look(tr)
	base := render.MomentCard{
		server: a.server_name(guild_id, tr)
		meta:   '${queue_name(rows[0].game.queue_id, tr)} · ${game_clock(rows[0].game.duration_s * time.second)}'
		trace:  tr.t('moment.trace', {})
	}
	if m.versus() {
		return versus_post(base, m, games_until(history, m.left[0].key, ended), games_until(history,
			m.right[0].key, ended), look, tr), true
	}
	mut lists := [][]stats.Game{}
	for r in m.left {
		lists << games_until(history, r.key, ended)
	}
	return together_post(base, m, stats.squad(lists), look, tr), true
}

fn games_until(history []stats.RivalGames, key string, until time.Time) []stats.Game {
	for h in history {
		if h.key == key {
			return h.games.filter(it.ended <= until)
		}
	}
	return []
}

fn (l StaticLook) moment_rows(people []stats.Rival) []render.MomentRow {
	mut out := []render.MomentRow{}
	for p in people {
		g := p.game
		out << render.MomentRow{
			name:   p.name
			detail: '${g.kills}/${g.deaths}/${g.assists} · ${l.champion_name(g.champion, '')}'
			square: l.square(g.champion)
		}
	}
	return out
}

fn versus_post(base render.MomentCard, m stats.Moment, winner []stats.Game, loser []stats.Game, look StaticLook, tr i18n.Translator) MomentPost {
	w, l := m.left[0], m.right[0]
	met := stats.meetings(winner, loser)
	h := stats.head_to_head(met)
	monday := week_start(w.game.ended)
	week := met.filter(!it.together && it.a.win && it.a.ended >= monday).len
	groups := m.left.len + m.right.len > 2
	mut headline := tr.p('moment.beat', m.left.len, {
		'winners': name_list(m.left, tr)
		'losers':  name_list(m.right, tr)
	})
	if m.kind == .lane && !groups {
		headline += ' ' + tr.t('moment.lane.${w.game.position}', {})
	}
	nth := {
		'nth': ordinal(week, 'ª', tr)
	}
	if week > 1 && !groups {
		headline += ' ' + tr.t('moment.again', nth)
	}
	score := '${h.a_wins} – ${h.b_wins}'
	// With more than two members, the record is the one of the first of each side: say whose.
	pair := '${w.name} – ${l.name}'
	record := if groups {
		tr.t('moment.record_of', {
			'a':     '**${input.escape_markdown(w.name)}**'
			'b':     '**${input.escape_markdown(l.name)}**'
			'score': score
		})
	} else {
		tr.t('moment.record', {
			'score': score
		})
	}
	return MomentPost{
		summary: '${headline}. ${record}'
		card:    render.MomentCard{
			...base
			tone:  .versus
			label: if m.kind == .lane {
				tr.t('moment.label.lane.${w.game.position}', {})
			} else {
				tr.t('moment.label.beat', {})
			}
			left:  render.MomentSide{
				splash: look.splash(w.game.champion)
				result: tr.t('panel.win', {})
				won:    true
				rows:   look.moment_rows(m.left)
			}
			right: render.MomentSide{
				splash: look.splash(l.game.champion)
				result: tr.t('panel.loss', {})
				rows:   look.moment_rows(m.right)
			}
			score: score
			under: if groups { pair } else { tr.t('moment.against', {}) }
			note:  if week > 1 { tr.t('moment.week_win', nth) } else { '' }
		}
	}
}

fn together_post(base render.MomentCard, m stats.Moment, squad []stats.Game, look StaticLook, tr i18n.Translator) MomentPost {
	results := squad.map(it.win)
	r := stats.record(results)
	run := stats.streak(results)
	won := m.kind != .lost
	headline := if m.kind == .carried {
		tr.t('moment.carried', {
			'a': name_list(m.left[..1], tr)
			'b': name_list(m.left[1..], tr)
		})
	} else {
		tr.t(if won { 'moment.won' } else { 'moment.lost' }, {
			'names': name_list(m.left, tr)
		})
	}
	score := tr.t('profile.record', {
		'wins':   tr.int(r.wins)
		'losses': tr.int(r.losses)
	})
	streak := if run.count >= stats.moment_streak {
		tr.p(if run.win { 'moment.streak.win' } else { 'moment.streak.loss' }, run.count,
			{})
	} else {
		''
	}
	mut summary := headline + '. ' + tr.t('moment.team_record', {
		'score': score
	})
	if streak != '' {
		summary += ', ' + streak
	}
	half := (m.left.len + 1) / 2
	return MomentPost{
		summary: summary
		card:    render.MomentCard{
			...base
			tone:  if won { .win } else { .loss }
			label: tr.t(if won { 'moment.label.won' } else { 'moment.label.lost' }, {})
			left:  render.MomentSide{
				splash: look.splash(m.left[0].game.champion)
				rows:   look.moment_rows(m.left[..half])
			}
			right: render.MomentSide{
				splash: look.splash(m.left[half].game.champion)
				rows:   look.moment_rows(m.left[half..])
			}
			score: score
			under: tr.p('moment.together', results.len, {})
			note:  streak
		}
	}
}

// moment posts a shared match once in the server's moments channel. A failed send fails the
// job, which retries; a channel that is gone skips the moment.
pub fn (mut p FeedPoster) moment(n tracking.MomentNotice) ! {
	mut feeds := p.app.feeds
	f := feeds.feeds(n.guild_id)!.filter(it.kind == store.feed_moment)[0] or { return }
	if feeds.post_of(n.guild_id, f.kind, n.match_id)!.channel_id != 0 {
		return
	}
	post, found := p.app.moment_post(n.guild_id, n.match_id, feed_translator(f))!
	if !found {
		return
	}
	mut report := FeedReport{}
	p.post(f, n.match_id, '', FeedMessage{
		content: post.summary
		card:    post.card.render(p.app.card_renderer()!)!
		alt:     post.summary.replace('**', '')
	}, mut report)!
	if report.posted > 0 {
		mut metrics := p.app.metrics
		metrics.inc('alerts_total', 'Alerts posted', {
			'kind': store.feed_moment
		}, 1)
	} else if feeds.post_of(n.guild_id, f.kind, n.match_id)!.channel_id == 0 {
		return error('moment: the post failed')
	}
}

// handle works the moment jobs of the tracking engine in the worker.
pub fn (mut p FeedPoster) handle_moment(job store.Job) ! {
	p.moment(tracking.decode_moment(job.payload)!)!
}
