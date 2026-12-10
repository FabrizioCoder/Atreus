module commands

import hash.fnv1a
import i18n
import obs
import render
import stats
import store
import time

// The live panel (#47): one message per server, edited in place as games start and end. It
// shows who is playing now and the latest results. It reads only what tracking stored (the
// live game of each account, the games it handled, the LP snapshots), so it asks Riot nothing:
// its cost is tracking's, which the budget guard already stretches (#52). An unchanged panel
// is not drawn again, except every half hour so its time shows it is alive.

const panel_item = 'panel' // one panel message per server
const panel_recent_for = 24 * time.hour // results older than this are left out
const panel_alive_every = 30 // minutes

// PanelPerson is who an account belongs to: the Discord user who linked it, whose accounts
// share one name (their primary account's), or the account alone.
struct PanelPerson {
	key    string
	name   string
	member bool // linked by a Discord user
}

// PanelGroup is one game row: the people in one game.
struct PanelGroup {
	people   []PanelPerson
	queue    int
	champion int // the first person's
	start    time.Time
	game     string // platform:game id
}

fn (a &App) panel_people(accounts []store.TrackedAccount) map[string]PanelPerson {
	mut out := map[string]PanelPerson{}
	mut names := map[u64]string{}
	mut acc := a.accounts
	for t in accounts {
		owner := acc.owner(t.puuid) or { u64(0) }
		if owner == 0 {
			out[t.puuid] = PanelPerson{
				key:  'p:${t.puuid}'
				name: t.game_name
			}
			continue
		}
		if owner !in names {
			linked := acc.accounts(owner) or { []store.LinkedAccount{} }
			names[owner] = if linked.len > 0 { linked[0].game_name } else { t.game_name }
		}
		out[t.puuid] = PanelPerson{
			key:    'u:${owner}'
			name:   names[owner]
			member: true
		}
	}
	return out
}

// panel_groups puts the accounts in game into one row per game, each person once, the longest
// running game first; games still loading go last.
fn panel_groups(accounts []store.TrackedAccount, people map[string]PanelPerson) []PanelGroup {
	mut order := []string{}
	mut by_game := map[string][]store.TrackedAccount{}
	for t in accounts {
		if t.tier != store.tier_in_game || t.game_id == 0 {
			continue
		}
		key := '${t.platform}:${t.game_id}'
		if key !in by_game {
			order << key
		}
		by_game[key] << t
	}
	mut out := []PanelGroup{}
	for key in order {
		mut members := by_game[key].clone()
		members.sort_with_compare(fn [people] (x &store.TrackedAccount, y &store.TrackedAccount) int {
			return compare_strings(people[x.puuid].name.to_lower(), people[y.puuid].name.to_lower())
		})
		mut seen := map[string]bool{}
		mut group := []PanelPerson{}
		for t in members {
			p := people[t.puuid] or {
				PanelPerson{
					key:  'p:${t.puuid}'
					name: t.game_name
				}
			}
			if !seen[p.key] {
				seen[p.key] = true
				group << p
			}
		}
		first := members[0]
		out << PanelGroup{
			people:   group
			queue:    first.game_queue
			champion: first.game_champion
			start:    first.game_start
			game:     key
		}
	}
	out.sort_with_compare(fn (x &PanelGroup, y &PanelGroup) int {
		xs := x.start.unix() > 0
		ys := y.start.unix() > 0
		if xs != ys {
			return if xs { -1 } else { 1 }
		}
		if x.start != y.start {
			return if x.start < y.start { -1 } else { 1 }
		}
		return compare_strings(x.game, y.game)
	})
	return out
}

// game_clock is a game's time: 12:40, 63:05.
fn game_clock(d time.Duration) string {
	s := if d > 0 { int(d / time.second) } else { 0 }
	return '${s / 60:02}:${s % 60:02}'
}

fn ranked_queue_of(queue_id int) string {
	return match queue_id {
		420 { 'RANKED_SOLO_5x5' }
		440 { 'RANKED_FLEX_SR' }
		else { '' }
	}
}

// LivePanel is the panel ready to post; `version` changes when what it shows changes.
struct LivePanel {
	card    render.LivePanelCard
	version string
	summary string
	playing int
}

fn (a &App) live_panel(guild_id u64, now time.Time, tr i18n.Translator) !LivePanel {
	mut reg := a.tracking
	accounts := reg.guild_tracked(guild_id)!
	people := a.panel_people(accounts)
	groups := panel_groups(accounts, people)
	look := a.static_look(tr)
	mut key := []string{}
	mut playing := 0
	for g in groups {
		playing += g.people.len
	}
	shown := if groups.len > render.panel_games { groups[..render.panel_games] } else { groups }
	mut games := []render.PanelGame{}
	for g in shown {
		queue := queue_name(g.queue, tr)
		games << render.PanelGame{
			names:   g.people.map(it.name).join(' · ')
			queue:   match g.people.len {
				1 { queue }
				2 { '${queue} · ${tr.t('panel.duo', {})}' }
				else {
					'${queue} · ${tr.t('panel.together', {
						'n': tr.int(g.people.len)
					})}'
				}
			}
			elapsed: if g.start.unix() > 0 { game_clock(now - g.start) } else { '' }
			square:  look.square(g.champion)
			member:  g.people.any(it.member)
		}
		key << '${g.game}/${g.champion}/${g.people.map(it.key).join('+')}'
	}
	if groups.len > 0 {
		// The game times move every minute.
		key << 'clock:${now.unix() / 60}'
	}
	puuids := accounts.map(it.puuid)
	mut ms := a.matches
	played := ms.recent(puuids, now.add(-panel_recent_for), render.panel_results(shown.len))!
	mut results := []render.PanelResult{}
	for g in played {
		result := results_entry(a, g, people, look, tr)
		results << result
		key << '${g.game.match_id}/${g.player.puuid}/${result.change}/${result.detail}'
	}
	key << 'alive:${now.unix() / (panel_alive_every * 60)}'
	updated := now.hhmm()
	card := render.LivePanelCard{
		channel:      a.server_name(guild_id, tr)
		updated:      tr.t('panel.updated', {
			'time': updated
		})
		title:        if playing == 0 {
			tr.t('panel.nobody', {})
		} else {
			tr.p('panel.playing', playing, {})
		}
		playing_now:  playing > 0
		more:         if groups.len > shown.len {
			tr.p('panel.more', groups.len - shown.len, {})
		} else {
			''
		}
		playing:      games
		recent_label: tr.t('panel.recent', {})
		recent:       results
		empty:        tr.t('panel.no_recent', {})
		trace:        tr.p('panel.trace', accounts.len, {})
	}
	return LivePanel{
		card:    card
		version: fnv1a.sum64_string(key.join('|')).hex()
		summary: if playing == 0 {
			tr.t('panel.summary.nobody', {
				'time': '<t:${now.unix()}:R>'
			})
		} else {
			tr.p('panel.summary.playing', playing, {
				'time': '<t:${now.unix()}:R>'
			})
		}
		playing: playing
	}
}

// results_entry is one recent game: the result, the rank after it and the LP it moved, both
// read from the snapshots around its end.
fn results_entry(a &App, g store.PlayedGame, people map[string]PanelPerson, look StaticLook, tr i18n.Translator) render.PanelResult {
	name := (people[g.player.puuid] or { PanelPerson{} }).name
	outcome := tr.t(if g.player.win { 'panel.win' } else { 'panel.loss' }, {})
	mut detail := '${outcome} · ${queue_name(g.game.queue_id, tr)}'
	mut change := ''
	mut up := false
	queue := ranked_queue_of(g.game.queue_id)
	if queue != '' {
		end := g.game.game_end()
		mut snaps := a.snapshots
		history := snaps.history(g.player.puuid, queue, end.add(-14 * 24 * time.hour)) or {
			a.log.debug('panel snapshots unavailable', obs.err_fields(err))
			[]store.LpSnapshot{}
		}
		if after := history.filter(it.taken_at >= end)[0] {
			detail = '${outcome} · ${rank_name(after.tier, after.division, tr)} ${tr.int(after.lp)} LP'
		}
		deltas := stats.lp_deltas([
			stats.Game{
				match_id: g.game.match_id
				queue:    g.game.queue_id
				ended:    end
			},
		], history, g.game.queue_id)
		if d := deltas[g.game.match_id] {
			change = signed(d)
			up = d >= 0
		}
	}
	return render.PanelResult{
		name:   name
		detail: detail
		change: change
		up:     up
		square: look.square(g.player.champion_id)
	}
}

// panel_round keeps each server's live panel: posted when the feed is turned on, then the same
// message edited when what it shows changes. A deleted message is posted again.
fn (mut p FeedPoster) panel_round(now time.Time, mut report FeedReport) ! {
	mut feeds := p.app.feeds
	all := feeds.feeds_of(store.feed_live)!
	for f in all {
		old := feeds.post_of(f.guild_id, f.kind, panel_item)!
		tr := feed_translator(f)
		panel := p.app.live_panel(f.guild_id, now, tr) or {
			p.app.log.warn('live panel failed', obs.err_fields(err))
			report.failed++
			continue
		}
		live := old.channel_id == f.channel_id && old.message_id != 0
			&& old.version != store.feed_closed
		if live && old.version == panel.version {
			continue
		}
		image := panel.card.render(p.app.card_renderer()!) or {
			p.app.log.warn('live panel card failed', obs.err_fields(err))
			report.failed++
			continue
		}
		m := FeedMessage{
			content: panel.summary
			card:    image
			alt:     tr.p('panel.alt', panel.playing, {})
		}
		if live {
			p.edit(old, panel.version, m, mut report)!
			continue
		}
		// Nothing posted yet, the message is gone, or the feed moved to another channel.
		if old.channel_id != 0 {
			feeds.unclaim(f.guild_id, f.kind, panel_item)!
		}
		p.post(f, panel_item, panel.version, m, mut report)!
	}
}
