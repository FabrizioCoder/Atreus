module commands

import i18n
import input
import json2
import obs
import render
import riot
import stats
import store
import time
import veyfert

// /leaderboard (#45): the players a server tracks, ranked in one queue by rank, win rate or
// games this week, from the LP snapshots tracking records. A weekly post through /alerts keeps
// one message per server and edits it every Monday at 09:00 UTC.

pub enum BoardQueue {
	solo  @[veyfert.Label: 'Solo/Duo']
	flex  @[veyfert.Label: 'Flex']
}

fn (q BoardQueue) queue_type() string {
	return match q {
		.solo { riot.queue_solo }
		.flex { riot.queue_flex }
	}
}

pub enum BoardChoice {
	rank     @[veyfert.Label: 'Rank']
	winrate  @[veyfert.Label: 'Win rate']
	games    @[veyfert.Label: 'Games this week']
}

fn (b BoardChoice) board() stats.Board {
	return match b {
		.rank { stats.Board.rank }
		.winrate { stats.Board.winrate }
		.games { stats.Board.games }
	}
}

@[veyfert.Contexts('guild')]
@[veyfert.Declare(name: 'leaderboard', description: 'The players this server tracks, ranked')]
@[veyfert.Integrations('guild_install')]
@[veyfert.Locale('leaderboard')]
pub struct Leaderboard {
	app &App
mut:
	queue ?BoardQueue  @[veyfert.Desc: 'Which queue; Solo/Duo when left out']
	board ?BoardChoice @[veyfert.Desc: 'Ranked by rank, win rate or games this week']
	cd    Cooldown
}

struct BoardArgs {
	guild_id u64
	queue    string // RANKED_SOLO_5x5, RANKED_FLEX_SR
	board    string // rank, winrate, games
}

fn (c Leaderboard) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	guild_id := (info.guild_id or {
		return UserError{
			key: 'error.guild_only'
		}
	}).u64()
	caller := info.user_id
	args := json2.encode(BoardArgs{
		guild_id: guild_id
		queue:    (c.queue or { BoardQueue.solo }).queue_type()
		board:    (c.board or { BoardChoice.rank }).str()
	})
	app.deferred(mut ctx, 'leaderboard', false, fn [app, args, caller] (tr i18n.Translator) !veyfert.MessageOptions {
		page := app.leaderboard_page(args, 0, false, tr)!
		return app.page_message('leaderboard', args, caller, 0, page, tr)!
	})!
}

fn board_of(name string) stats.Board {
	return match name {
		'winrate' { stats.Board.winrate }
		'games' { stats.Board.games }
		else { stats.Board.rank }
	}
}

// iso_week is the ISO 8601 year and week of `t`: the week of its Thursday.
fn iso_week(t time.Time) (int, int) {
	thursday := t.add_days(4 - t.day_of_week())
	return thursday.year, (thursday.year_day() - 1) / 7 + 1
}

// board_players reads the standing of every player the guild tracks, now and a week ago.
fn (a &App) board_players(guild_id u64, queue string, now time.Time) !([]stats.BoardPlayer, map[string]store.TrackedAccount) {
	mut tracking := a.tracking
	mut snapshots := a.snapshots
	week_ago := now.add(-7 * 24 * time.hour)
	mut seen := map[string]store.TrackedAccount{}
	mut players := []stats.BoardPlayer{}
	for sub in tracking.guild_subscriptions(guild_id)! {
		if sub.puuid in seen {
			continue
		}
		acc, _ := tracking.account(sub.puuid)!
		seen[sub.puuid] = acc
		current, ranked := snapshots.latest_before(sub.puuid, queue, now.add(time.second))!
		mut then := ?stats.BoardStanding(none)
		old, found := snapshots.latest_before(sub.puuid, queue, week_ago)!
		if found {
			then = board_standing(old)
		} else {
			// Tracked during the week: its first record stands in for a week ago.
			week := snapshots.history(sub.puuid, queue, week_ago)!
			if week.len > 0 {
				then = board_standing(week[0])
			}
		}
		players << stats.BoardPlayer{
			puuid: sub.puuid
			name:  if acc.game_name != '' { acc.game_name } else { sub.puuid#[..8] }
			now:   if ranked { board_standing(current) } else { stats.BoardStanding{} }
			then:  then
		}
	}
	return players, seen
}

fn board_standing(s store.LpSnapshot) stats.BoardStanding {
	return stats.BoardStanding{
		tier:     s.tier
		division: s.division
		lp:       s.lp
		wins:     s.wins
		losses:   s.losses
	}
}

// board_pages is how many pages `n` places fill: three on the podium and five rows on the
// first, then eleven rows each.
fn board_pages(n int) int {
	first := 3 + render.board_first_rows
	if n <= first {
		return 1
	}
	return 1 + (n - first + render.board_page_rows - 1) / render.board_page_rows
}

fn (a &App) leaderboard_page(raw string, page int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[BoardArgs](raw)!
	board := board_of(args.board)
	now := time.now()
	players, accounts := a.board_players(args.guild_id, args.queue, now)!
	rows, left := stats.rank_board(players, board)
	pages := board_pages(rows.len)
	p := if page < 0 {
		0
	} else if page >= pages {
		pages - 1
	} else {
		page
	}
	first := 3 + render.board_first_rows
	shown := if p == 0 {
		rows#[..first]
	} else {
		rows#[first + (p - 1) * render.board_page_rows..first + p * render.board_page_rows]
	}
	look := a.static_look(tr)
	mut entries := []render.BoardEntry{}
	for row in shown {
		entries << a.board_entry(row, board, accounts[row.player.puuid] or { store.TrackedAccount{} },
			look, tr)
	}
	server := a.server_name(args.guild_id, tr)
	queue := tr.t(rank_queue_key(args.queue), {})
	_, week := iso_week(now)
	mut sub := tr.p('leaderboard.sub.${args.board}', players.len, {
		'min': stats.min_board_games.str()
	})
	if left > 0 {
		sub += tr.p('leaderboard.left', left, {})
	}
	card := render.LeaderboardCard{
		command: '/' + tr.t('cmd.leaderboard.name', {})
		meta:    tr.t('leaderboard.meta', {
			'queue': queue
			'week':  week.str()
		})
		title:   server
		sub:     sub
		podium:  if p == 0 { entries#[..3] } else { [] }
		rows:    if p == 0 { entries#[3..] } else { entries }
		empty:   tr.t(if players.len == 0 { 'leaderboard.none' } else { 'leaderboard.empty' }, {})
		trace:   tr.t('leaderboard.trace', {})
	}
	mut top := []string{}
	for row in rows#[..3] {
		top << '${row.position}. ${input.escape_markdown(row.player.name)} (${board_value(row, board, tr)})'
	}
	mut labels := []string{}
	for i in 0 .. pages {
		labels << tr.t('leaderboard.page', {
			'n': (i + 1).str()
		})
	}
	return Page{
		image:   card.render(a.card_renderer()!)!
		alt:     tr.t('leaderboard.alt', {
			'server': server
			'queue':  queue
		})
		summary: '**${input.escape_markdown(server)}** · ${queue} · ' + if top.len > 0 {
			top.join(' · ')
		} else {
			card.empty
		}
		labels:  labels
	}
}

// server_name is the server's name, read from Discord once every few hours.
fn (a &App) server_name(guild_id u64, tr i18n.Translator) string {
	mut kv := a.kv
	key := 'atreus:guild_name:${guild_id}'
	if got := kv.get(key) {
		if got.found && got.value != '' {
			return got.value
		}
	}
	if f := a.guild_name {
		name := f(guild_id)
		if name != '' {
			kv.set(key, name, 6 * time.hour) or {}
			return name
		}
	}
	return tr.t('leaderboard.title', {})
}

// board_value is what a row is ranked by, as shown on the podium.
fn board_value(row stats.BoardRow, board stats.Board, tr i18n.Translator) string {
	now := row.player.now
	return match board {
		.rank {
			'${tr.int(now.lp)} LP'
		}
		.winrate {
			tr.percent(row.score, 0)
		}
		.games {
			tr.p('leaderboard.games', i64(row.score), {})
		}
	}
}

fn (a &App) board_entry(row stats.BoardRow, board stats.Board, acc store.TrackedAccount, look StaticLook, tr i18n.Translator) render.BoardEntry {
	now := row.player.now
	tier := if now.tier != '' {
		rank_name(now.tier, now.division, tr)
	} else {
		tr.t('leaderboard.unranked', {})
	}
	games := now.wins + now.losses
	rate := if games > 0 { tr.percent(f64(now.wins) / f64(games), 0) } else { '—' }
	move, moved := if board == .games {
		render.Move.no, ''
	} else if m := row.moved {
		if m > 0 {
			render.Move.up, '+${m}'
		} else if m < 0 {
			render.Move.down, '${m}'
		} else {
			render.Move.same, if row.position <= 3 { tr.t('leaderboard.same_pos', {}) } else { '=' }
		}
	} else {
		render.Move.new, tr.t('leaderboard.new', {})
	}
	// The player's top mastery champion, for the podium splash and the row square.
	mut champion := 0
	if p := riot.parse_platform(acc.platform) {
		if mut rc := a.riot_client() {
			if m := rc.mastery_top(p, row.player.puuid, 1) {
				if m.len > 0 {
					champion = m[0].champion_id
				}
			} else {
				a.log.debug('leaderboard mastery unavailable', obs.err_fields(err))
			}
		}
	}
	return render.BoardEntry{
		position: row.position
		name:     row.player.name
		tier:     tier
		value:    board_value(row, board, tr)
		detail:   if now.tier != '' { '${tier} · ${tr.int(now.lp)} LP' } else { tier }
		side:     if board == .winrate {
			tr.p('leaderboard.games', games, {})
		} else {
			tr.t('leaderboard.wr', {
				'rate': rate
			})
		}
		move:     move
		moved:    moved
		emblem:   if now.tier != '' { look.emblem(now.tier) } else { '' }
		splash:   if row.position <= 3 { look.splash(champion) } else { '' }
		square:   look.square(champion)
	}
}

// leaderboard_round keeps each server's weekly leaderboard: posted when the feed is turned on,
// then the same message edited from every Monday 09:00 UTC. A deleted message is posted again.
fn (mut p FeedPoster) leaderboard_round(now time.Time, mut report FeedReport) ! {
	mut feeds := p.app.feeds
	all := feeds.feeds_of(store.feed_leaderboard)!
	if all.len == 0 {
		return
	}
	// The week turns on Monday at 09:00 UTC.
	year, week := iso_week(now.add(-9 * time.hour))
	version := '${year}-W${week:02}'
	for f in all {
		old := feeds.post_of(f.guild_id, f.kind, board_item)!
		if old.channel_id != 0 && old.version == version && old.channel_id == f.channel_id {
			continue
		}
		tr := feed_translator(f)
		args := json2.encode(BoardArgs{
			guild_id: f.guild_id
			queue:    riot.queue_solo
			board:    'rank'
		})
		page := p.app.leaderboard_page(args, 0, false, tr) or {
			p.app.log.warn('leaderboard card failed', obs.err_fields(err))
			report.failed++
			continue
		}
		m := FeedMessage{
			content: page.summary
			card:    page.image
			alt:     page.alt
		}
		if old.channel_id == f.channel_id && old.message_id != 0 && old.version != store.feed_closed {
			p.edit(old, version, m, mut report)!
			continue
		}
		// Nothing posted yet, the message is gone, or the feed moved to another channel.
		if old.channel_id != 0 {
			feeds.unclaim(f.guild_id, f.kind, board_item)!
		}
		p.post(f, board_item, version, m, mut report)!
	}
}

const board_item = 'board' // one leaderboard message per server, edited every week
