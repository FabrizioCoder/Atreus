module commands

import i18n
import render
import riot
import stats
import store
import time
import tracking

// Rank announcements (#44): after a tracked player's ranked game, a promotion, demotion,
// placement or apex new high gets its own card in the channel that follows them. Only a change
// of tier or division counts, so a promotion series announces nothing until it is won. The
// post is claimed in feed_posts per guild, so a restart or a retried job never posts it twice.

pub const feed_rank = 'rank' // the feed_posts kind of rank announcements

const rank_history = 60 * 24 * time.hour // how far back the climb ladder looks

// rank_alert posts the rank change a notice carries, if any. `role` is the name of the rank
// role the player was just given, for the footer; '' when none.
pub fn (a &App) rank_alert(n tracking.Notice, role string, mut out Outbox) ! {
	if n.queue == '' {
		return
	}
	mut snapshots := a.snapshots
	past := snapshots.history(n.puuid, n.queue, time.now().add(-rank_history))!
	move := stats.rank_move(n.before.tier, n.before.division, n.after.tier, n.after.division,
		n.after.lp, best_lp(past, n.after))
	if move == .none {
		return
	}
	a.post_once(n, feed_rank, '${n.puuid}:${n.queue}:${n.match_id}', mut out, fn [a, n, move, past, role] () !FeedMessage {
		return a.rank_message(n, move, past, role)
	})!
}

// best_lp is the highest LP recorded in the tier of `after` before it, -1 when none. The last
// snapshot is the standing after the game, recorded before the notice was queued.
fn best_lp(past []store.LpSnapshot, after tracking.Standing) int {
	mut best := -1
	for i, s in past {
		if i == past.len - 1 && s.tier == after.tier && s.division == after.division
			&& s.lp == after.lp {
			break
		}
		if s.tier == after.tier && s.lp > best {
			best = s.lp
		}
	}
	return best
}

fn rank_queue_key(queue string) string {
	return if queue == 'RANKED_FLEX_SR' { 'queue.flex' } else { 'queue.solo' }
}

// rank_message draws the announcement in the guild's language.
fn (a &App) rank_message(n tracking.Notice, move stats.RankMove, past []store.LpSnapshot, role string) !FeedMessage {
	tr := a.guild_translator(n.guild_id)
	mut t := a.tracking
	acc, _ := t.account(n.puuid)!
	riot_id := shown_id(acc.game_name, acc.tag_line)
	queue := tr.t(rank_queue_key(n.queue), {})
	region := riot.parse_platform(n.platform) or { riot.Platform.na1 }.short()
	rank := rank_name(n.after.tier, n.after.division, tr)
	kind := match move {
		.placement { render.RankUpKind.placement }
		.demotion { render.RankUpKind.demotion }
		.peak { render.RankUpKind.peak }
		else { render.RankUpKind.promotion }
	}
	key := kind.str()
	lp := tr.int(n.after.lp)
	from := match move {
		.placement {
			tr.t('rankup.from_unranked', {})
		}
		.peak {
			tr.t('rankup.from_peak', {
				'lp': tr.int(best_lp(past, n.after))
			})
		}
		else {
			tr.t('rankup.from', {
				'rank': rank_name(n.before.tier, n.before.division, tr)
				'lp':   tr.int(n.before.lp)
			})
		}
	}
	hero := if move == .peak {
		tr.t('rankup.peak_hero', {
			'rank': rank
			'lp':   lp
		})
	} else {
		rank
	}
	look := a.static_look(tr)
	now := time.now()
	card := render.RankUpCard{
		kind:    kind
		channel: tr.t('rankup.header', {})
		label:   tr.t('rankup.label.${key}', {})
		player:  acc.game_name
		tier:    hero
		from:    from
		emblem:  look.emblem(n.after.tier)
		glow:    render.tier_color(n.after.tier)
		ladder:  climb(past, n.after, now, tr)
		week:    a.rank_week(n, now, tr)
		trace:   if role != '' {
			tr.t('rankup.trace_role', {
				'riot_id': '${acc.game_name}#${acc.tag_line}'
				'role':    role
			})
		} else {
			tr.t('rankup.trace', {
				'riot_id': '${acc.game_name}#${acc.tag_line}'
				'queue':   queue
				'region':  region
			})
		}
	}
	return FeedMessage{
		content: tr.t('rankup.summary.${key}', {
			'riot_id': riot_id
			'rank':    rank
			'lp':      lp
			'queue':   queue
		})
		card:    card.render(a.card_renderer()!)!
		alt:     tr.t('rankup.alt', {
			'riot_id': '${acc.game_name}#${acc.tag_line}'
			'rank':    hero
		})
	}
}

// climb is the last steps of the ladder: each tier and division the player reached, with
// when, ending at the standing after the game.
fn climb(past []store.LpSnapshot, after tracking.Standing, now time.Time, tr i18n.Translator) []render.LadderStep {
	mut steps := []render.LadderStep{}
	mut last := ''
	for s in past {
		if stats.rank_step(s.tier, s.division) == none {
			continue
		}
		step := '${s.tier} ${s.division}'
		if step != last {
			steps << render.LadderStep{rank_name(s.tier, s.division, tr), climb_when(now - s.taken_at,
				tr)}
			last = step
		}
	}
	if last != '${after.tier} ${after.division}' {
		steps << render.LadderStep{rank_name(after.tier, after.division, tr), climb_when(0, tr)}
	}
	return if steps.len > 3 { steps[steps.len - 3..] } else { steps }
}

// climb_when: today, yesterday, then days ago.
fn climb_when(d time.Duration, tr i18n.Translator) string {
	days := i64(d / (24 * time.hour))
	return match days {
		0 {
			tr.t('rankup.today', {})
		}
		1 {
			tr.t('time.yesterday', {})
		}
		else {
			tr.t('time.ago', {
				'time': tr.p('time.days', days, {})
			})
		}
	}
}

// rank_week sums the games of the last seven days from the snapshots: the record now against
// the one a week ago, or the oldest one this week. Empty without games to count.
fn (a &App) rank_week(n tracking.Notice, now time.Time, tr i18n.Translator) string {
	mut snapshots := a.snapshots
	week_ago := now.add(-7 * 24 * time.hour)
	mut base, found := snapshots.latest_before(n.puuid, n.queue, week_ago) or {
		store.LpSnapshot{}, false
	}
	if !found {
		week := snapshots.history(n.puuid, n.queue, week_ago) or { [] }
		if week.len == 0 {
			return ''
		}
		base = week[0]
	}
	wins := n.after.wins - base.wins
	losses := n.after.losses - base.losses
	if wins < 0 || losses < 0 || wins + losses == 0 {
		return ''
	}
	return tr.p('rankup.week', wins + losses, {
		'wins':   tr.int(wins)
		'losses': tr.int(losses)
		'rate':   tr.percent(f64(wins) / f64(wins + losses), 1)
	})
}
