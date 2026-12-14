module commands

import i18n
import input
import obs
import render
import riot
import stats
import store
import time

// Recaps (#48): the `recap` feed posts a server's week every Monday from 09:00 UTC and its day
// at 23:00 UTC. Both come from what tracking stored: the games of the tracked players and
// their LP snapshots. No Riot call is made. A period without games posts nothing.

struct RecapPeriod {
	start time.Time
	end   time.Time
	week  bool
	item  string // the feed post item: week:2026-W48, day:2026-12-09
}

const recap_post_version = 'recap'
const recap_nothing = 'nothing' // the version of a period that had nothing to post

fn utc_midnight(t time.Time) time.Time {
	return time.unix(t.unix() - t.unix() % 86400)
}

// recaps_due is what a round may post at `now`: last week, all Monday from 09:00 UTC, and the
// day, from 23:00 UTC for two hours. Outside these windows (a feed turned on mid-week) nothing
// old is posted.
fn recaps_due(now time.Time) []RecapPeriod {
	mut out := []RecapPeriod{}
	monday := now.add(-9 * time.hour)
	if monday.day_of_week() == 1 {
		end := utc_midnight(monday)
		start := end.add_days(-7)
		year, week := iso_week(start)
		out << RecapPeriod{
			start: start
			end:   end
			week:  true
			item:  'week:${year}-W${week:02}'
		}
	}
	evening := now.add(-23 * time.hour)
	if evening.hour < 2 {
		start := utc_midnight(evening)
		out << RecapPeriod{
			start: start
			end:   start.add_days(1)
			item:  'day:${start.ymmdd()}'
		}
	}
	return out
}

// recap_lp is the Solo/Duo LP one account moved in a period: from the last standing before it
// (or the first one in it, after placements) to the last one in it. None without a snapshot in
// the period.
fn (a &App) recap_lp(puuid string, period RecapPeriod) ?int {
	mut snaps := a.snapshots
	inside := (snaps.history(puuid, riot.queue_solo, period.start) or { return none }).filter(it.taken_at < period.end)
	if inside.len == 0 {
		return none
	}
	last := inside.last()
	first, had := snaps.latest_before(puuid, riot.queue_solo, period.start) or { return none }
	from := if had { first } else { inside[0] }
	return stats.lp_moved(from.tier, from.division, from.lp, last.tier, last.division,
		last.lp)
}

fn (a &App) recap_players(guild_id u64, period RecapPeriod) ![]stats.RecapPlayer {
	mut reg := a.tracking
	accounts := reg.guild_tracked(guild_id)!
	people := a.panel_people(accounts)
	mut order := []string{}
	mut names := map[string]string{}
	mut owner := map[string]string{} // puuid → person
	for t in accounts {
		p := people[t.puuid] or { continue }
		if p.key !in names {
			order << p.key
			names[p.key] = p.name
		}
		owner[t.puuid] = p.key
	}
	mut games := map[string][]stats.RecapGame{}
	mut ms := a.matches
	for g in ms.recent(accounts.map(it.puuid), period.start, 5000)! {
		if g.game.game_end() >= period.end {
			continue
		}
		games[owner[g.player.puuid]] << stats.RecapGame{
			ended:    g.game.game_end()
			win:      g.player.win
			kills:    g.player.kills
			deaths:   g.player.deaths
			assists:  g.player.assists
			champion: g.player.champion_id
		}
	}
	mut lp := map[string]int{}
	for t in accounts {
		if moved := a.recap_lp(t.puuid, period) {
			lp[owner[t.puuid]] += moved
		}
	}
	return order.map(stats.RecapPlayer{
		key:   it
		name:  names[it]
		games: games[it]
		lp:    if it in lp { ?int(lp[it]) } else { none }
	})
}

fn date_label(t time.Time, tr i18n.Translator) string {
	return '${t.day} ${tr.t('month.short.${t.month}', {})}'
}

struct RecapPost {
	card    render.RecapCard
	summary string
	games   int
	moved   bool // someone's LP moved in the period
}

fn recap_tile(label string, award ?stats.RecapAward, tone render.AwardTone, value string, look StaticLook, tr i18n.Translator) render.RecapTile {
	w := award or {
		return render.RecapTile{
			label: tr.t(label, {})
			value: '—'
			name:  tr.t('recap.nobody', {})
			tone:  tone
		}
	}
	return render.RecapTile{
		label:  tr.t(label, {})
		value:  value
		name:   w.name
		square: look.square(w.champion)
		tone:   tone
	}
}

fn award_value(award ?stats.RecapAward) f64 {
	w := award or { return 0 }
	return w.value
}

// recap_pair is the pair of the week (#77); false for a day, or when no two members who allow
// head-to-head met enough.
fn (a &App) recap_pair(guild_id u64, period RecapPeriod) !(stats.Pairing, bool) {
	if !period.week {
		return stats.Pairing{}, false
	}
	people := a.rivals(guild_id)!
	if people.len < 2 {
		return stats.Pairing{}, false
	}
	mut week := []stats.RivalGames{}
	for p in a.shared_games(people, period.start)! {
		week << stats.RivalGames{
			...p
			games: p.games.filter(it.ended < period.end)
		}
	}
	pair := stats.pair_of_the_week(week) or { return stats.Pairing{}, false }
	return pair, true
}

// top_champion is the champion someone played most in the games they shared.
fn top_champion(games []stats.Game) int {
	lines := stats.champion_lines(games)
	return if lines.len > 0 { lines[0].champion } else { 0 }
}

fn pair_score(p stats.Pairing, tr i18n.Translator) string {
	return if p.versus {
		'${p.against.wins} – ${p.against.losses}'
	} else {
		tr.t('profile.record', {
			'wins':   tr.int(p.as_duo.wins)
			'losses': tr.int(p.as_duo.losses)
		})
	}
}

fn (a &App) recap_post(guild_id u64, period RecapPeriod, tr i18n.Translator) !RecapPost {
	r := stats.recap(a.recap_players(guild_id, period)!)
	look := a.static_look(tr)
	tiles := [
		recap_tile('recap.award.climber', r.climber, .climb, '+${int(award_value(r.climber))} LP',
			look, tr),
		recap_tile('recap.award.games', r.most_games, .plain, tr.int(i64(award_value(r.most_games))),
			look, tr),
		recap_tile('recap.award.kda', r.best_kda, .plain, tr.decimal(award_value(r.best_kda),
			1), look, tr),
		recap_tile('recap.award.tilt', r.tilter, .tilt, tr.p('recap.streak', i64(award_value(r.tilter)),
			{}), look, tr),
	]
	rows := stats.race_rows(r.race, if period.week {
		render.recap_week_rows
	} else {
		render.recap_day_rows
	})
	_, week := iso_week(period.start)
	server := a.server_name(guild_id, tr)
	pair, met := a.recap_pair(guild_id, period)!
	span := if period.week { 'week' } else { 'day' }
	card := render.RecapCard{
		command:    server
		meta:       if period.week {
			tr.t('recap.meta.week', {
				'week': week.str()
				'from': date_label(period.start, tr)
				'to':   date_label(period.end.add_days(-1), tr)
			})
		} else {
			tr.t('recap.meta.day', {
				'date': date_label(period.start, tr)
			})
		}
		title:      tr.t('recap.title.${span}', {})
		tiles:      tiles
		race_label: tr.t('recap.race.${span}', {})
		race:       rows.map(render.RaceBar{
			name:   it.name
			lp:     it.lp
			square: look.square(it.champion)
		})
		empty:      tr.t('recap.race.empty', {})
		pair:       if met {
			?render.RecapPair(render.RecapPair{
				label:    tr.t(if pair.versus { 'recap.rivalry' } else { 'recap.duo' }, {})
				left:     pair.a.name
				right:    pair.b.name
				square_l: look.square(top_champion(pair.a.games))
				square_r: look.square(top_champion(pair.b.games))
				score:    pair_score(pair, tr)
			})
		} else {
			none
		}
		trace:      tr.t('recap.trace', {})
	}
	mut summary := tr.p('recap.summary.${span}', r.games, {
		'server': server
	})
	if c := r.climber {
		summary += ' ' + tr.t('recap.summary.climber', {
			'name': c.name
			'lp':   int(c.value).str()
		})
	}
	if met {
		summary += ' ' + tr.t(if pair.versus {
			'recap.summary.rivalry'
		} else {
			'recap.summary.duo'
		}, {
			'a':     input.escape_markdown(pair.a.name)
			'b':     input.escape_markdown(pair.b.name)
			'score': pair_score(pair, tr)
		})
	}
	return RecapPost{
		card:    card
		summary: summary
		games:   r.games
		moved:   r.race.any(it.lp != 0)
	}
}

// recap_round posts the recaps that are due, once per server and period.
fn (mut p FeedPoster) recap_round(now time.Time, mut report FeedReport) ! {
	periods := recaps_due(now)
	if periods.len == 0 {
		return
	}
	mut feeds := p.app.feeds
	for f in feeds.feeds_of(store.feed_recap)! {
		tr := feed_translator(f)
		for period in periods {
			old := feeds.post_of(f.guild_id, f.kind, period.item)!
			if old.channel_id != 0 {
				continue // posted, or nothing to post
			}
			post := p.app.recap_post(f.guild_id, period, tr) or {
				p.app.log.warn('recap failed', obs.err_fields(err))
				report.failed++
				continue
			}
			if post.games == 0 && !post.moved {
				_ := feeds.claim(store.FeedPost{
					guild_id:   f.guild_id
					kind:       f.kind
					item:       period.item
					channel_id: f.channel_id
					version:    recap_nothing
				})!
				continue
			}
			image := post.card.render(p.app.card_renderer()!) or {
				p.app.log.warn('recap card failed', obs.err_fields(err))
				report.failed++
				continue
			}
			p.post(f, period.item, recap_post_version, FeedMessage{
				content: post.summary
				card:    image
				alt:     post.summary
			}, mut report)!
		}
	}
}
