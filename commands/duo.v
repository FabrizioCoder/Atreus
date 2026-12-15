module commands

import i18n
import input
import json2
import math
import render
import riot
import stats
import store
import time
import veyfert

// /duo (#78): the members of this server to play ranked with. Only people the server follows
// with /track, with a linked account, who agreed to it in /privacy are suggested, from what
// tracking stored. Whoever asks needs only a linked account: Riot is asked for their rank when
// tracking does not keep it.

@[veyfert.Contexts('guild')]
@[veyfert.Declare(name: 'duo', description: 'Who in this server to duo with')]
@[veyfert.Integrations('guild_install')]
@[veyfert.Locale('duo')]
pub struct Duo {
	app &App
mut:
	queue ?BoardQueue @[veyfert.Desc: 'Which queue; Solo/Duo when left out']
	cd    Cooldown
}

struct DuoArgs {
	guild_id u64
	user_id  u64
	queue    string // RANKED_SOLO_5x5, RANKED_FLEX_SR
}

fn (c Duo) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	guild_id := (info.guild_id or {
		return UserError{
			key: 'error.guild_only'
		}
	}).u64()
	caller := info.user_id
	args := json2.encode(DuoArgs{
		guild_id: guild_id
		user_id:  caller.u64()
		queue:    (c.queue or { BoardQueue.solo }).queue_type()
	})
	app.deferred(mut ctx, 'duo', false, fn [app, args, caller] (tr i18n.Translator) !veyfert.MessageOptions {
		page := app.duo_page(args, 0, false, tr)!
		return app.page_message('duo', args, caller, 0, page, tr)!
	})!
}

// duo_rank is an account's last recorded standing in a queue.
fn (a &App) duo_rank(puuid string, queue string, now time.Time) !stats.DuoRank {
	mut snaps := a.snapshots
	s, _ := snaps.latest_before(puuid, queue, now.add(time.second))!
	return stats.DuoRank{
		tier:     s.tier
		division: s.division
		lp:       s.lp
	}
}

// duo_account is the account to queue with: the primary one, or the first with a rank. The
// recorded rank is current only while a server follows the account; otherwise Riot says it.
fn (a &App) duo_account(accounts []store.LinkedAccount, queue string, now time.Time) !(store.LinkedAccount, stats.DuoRank) {
	mut reg := a.tracking
	tracked := reg.tracked_among(accounts.map(it.puuid))!
	for acc in accounts {
		if acc.puuid in tracked {
			rank := a.duo_rank(acc.puuid, queue, now)!
			if rank.tier != '' {
				return acc, rank
			}
		}
		e := a.riot_rank(acc.platform, acc.puuid, queue)!
		if e.tier != '' {
			return acc, stats.DuoRank{
				tier:     e.tier
				division: e.rank
				lp:       e.league_points
			}
		}
	}
	return accounts[0], stats.DuoRank{}
}

struct DuoFound {
	name  string // who asks
	rank  stats.DuoRank
	picks stats.DuoPicks
	asked int // people who agreed to be suggested
}

fn (a &App) duo_find(args DuoArgs, now time.Time) !DuoFound {
	mut acc := a.accounts
	mut reg := a.tracking
	mut ms := a.matches
	linked := acc.accounts(args.user_id)!
	if linked.len == 0 {
		return UserError{
			key: 'duo.no_account'
		}
	}
	mine, rank := a.duo_account(linked, args.queue, now)!
	flex := args.queue == riot.queue_flex
	if rank.tier == '' && !flex {
		return UserError{
			key:  'duo.no_rank'
			args: {
				'name': input.escape_markdown(mine.game_name)
			}
		}
	}
	me := Member{
		key:    'u:${args.user_id}'
		name:   linked[0].game_name
		puuids: linked.map(it.puuid)
	}
	others := a.agreed(args.guild_id, .duo)!.filter(it.key != me.key)
	if others.len == 0 {
		return DuoFound{
			name: me.name
			rank: rank
		}
	}
	mut platforms := map[string]string{}
	for t in reg.guild_tracked(args.guild_id)! {
		platforms[t.puuid] = t.platform
	}
	mut people := [me]
	people << others
	mut puuids := []string{}
	for p in people {
		puuids << p.puuids
	}
	recent := ms.recent(puuids, now.add(-stats.duo_days * 24 * time.hour), rivalry_rows)!
	shared := a.shared_games(people, now.add(-rivalry_for))!
	mut players := []stats.DuoPlayer{}
	for i, p in people {
		mut ranks := []stats.DuoRank{}
		for id in p.puuids {
			// Accounts on another region cannot queue together.
			if i > 0 && platforms[id] == mine.platform {
				ranks << a.duo_rank(id, args.queue, now)!
			}
		}
		players << stats.DuoPlayer{
			key:    p.key
			name:   p.name
			ranks:  ranks
			games:  recent.filter(it.player.puuid in p.puuids).map(game_of(it))
			shared: shared[i].games
		}
	}
	return DuoFound{
		name:  me.name
		rank:  rank
		picks: stats.duo_picks(players[0], rank, players[1..], flex, mine.platform, now)
		asked: others.len
	}
}

fn (a &App) duo_page(raw string, _ int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[DuoArgs](raw)!
	now := time.now()
	f := a.duo_find(args, now)!
	look := a.static_look(tr)
	queue := tr.t(rank_queue_key(args.queue), {})
	role := f.picks.role
	shown := f.picks.picks#[..render.duo_rows]
	mut about := [duo_rank_name(f.rank, tr)]
	if role != '' {
		about << tr.t('role.${role}', {})
	}
	if f.picks.apart > 0 {
		about << tr.p('duo.apart', f.picks.apart, {})
	}
	if f.picks.away > 0 {
		about << tr.p('duo.away', f.picks.away, {
			'days': stats.duo_days.str()
		})
	}
	empty := if f.asked == 0 { tr.t('duo.nobody', {}) } else { tr.t('duo.none_fit', {}) }
	card := render.DuoCard{
		command: '/' + tr.t('cmd.duo.name', {})
		meta:    queue
		title:   tr.t('duo.title', {
			'name': f.name
		})
		sub:     about.join(' · ')
		rows:    shown.map(duo_row(it, role, now, look, tr))
		heads:   render.DuoHeads{
			together: tr.t('duo.head.together', {})
			roles:    tr.t('duo.head.roles', {})
			rank:     tr.t('duo.head.rank', {})
			last:     tr.t('duo.head.last', {})
		}
		empty:   empty
		hint:    tr.t('duo.hint', {})
		trace:   tr.t('duo.trace', {})
	}
	mut lines := []string{}
	for i, p in shown[..math.min(shown.len, 3)] {
		lines << '${i + 1}. **${input.escape_markdown(p.name)}** (${duo_reasons(p, role, tr).join(', ')})'
	}
	return Page{
		image:   card.render(a.card_renderer()!)!
		alt:     tr.t('duo.alt', {
			'name':  f.name
			'queue': queue
		})
		summary: '**${input.escape_markdown(card.title)}** · ${queue} · ' + if lines.len > 0 {
			lines.join(' · ')
		} else {
			'${empty} ${card.hint}'
		}
	}
}

fn duo_rank_name(r stats.DuoRank, tr i18n.Translator) string {
	return if r.tier == '' {
		tr.t('leaderboard.unranked', {})
	} else {
		rank_name(r.tier, r.division, tr)
	}
}

// duo_games is their record as a pair: '8V · 4D'.
fn duo_games(p stats.DuoPick, tr i18n.Translator) string {
	return tr.t('profile.record', {
		'wins':   tr.int(p.together.wins)
		'losses': tr.int(p.together.losses)
	})
}

// duo_role_text is why their roles fit: 'ADC + Soporte'.
fn duo_role_text(p stats.DuoPick, role string, tr i18n.Translator) string {
	return match p.fit {
		.unknown { '—' }
		.same { tr.t('duo.same_role', {}) }
		else { '${tr.t('role.${role}', {})} + ${tr.t('role.${p.role}', {})}' }
	}
}

// duo_gap is how far apart their ranks are.
fn duo_gap(p stats.DuoPick, tr i18n.Translator) string {
	steps := p.steps or { return '—' }
	if stats.is_apex(p.rank.tier) && steps == 0 {
		return tr.t('duo.gap_lp', {
			'n': tr.int(p.lp_gap)
		})
	}
	return if steps == 0 { tr.t('duo.same_rank', {}) } else { tr.p('duo.gap', steps, {}) }
}

fn duo_row(p stats.DuoPick, role string, now time.Time, look StaticLook, tr i18n.Translator) render.DuoRow {
	n := p.together.wins + p.together.losses
	mut sub := duo_rank_name(p.rank, tr)
	if p.role != '' {
		sub = '${tr.t('role.${p.role}', {})} · ${sub}'
	}
	return render.DuoRow{
		name:     p.name
		sub:      sub
		square:   look.square(p.champion)
		emblem:   if p.rank.tier != '' { look.emblem(p.rank.tier) } else { '' }
		together: render.DuoReason{
			text: if n > 0 { duo_games(p, tr) } else { '—' }
			note: if n > 0 { tr.percent(p.together.rate(), 0) } else { tr.t('duo.first', {}) }
			good: n >= stats.duo_games && p.together.rate() >= 0.5
		}
		roles:    render.DuoReason{
			text: duo_role_text(p, role, tr)
			good: p.fit in [.lane, .close]
		}
		rank:     render.DuoReason{
			text: duo_gap(p, tr)
			good: (p.steps or { 99 }) <= 2
		}
		last:     ago(now - p.last, tr)
	}
}

// duo_reasons are the same reasons in words, for the line above the card.
fn duo_reasons(p stats.DuoPick, role string, tr i18n.Translator) []string {
	mut out := []string{}
	n := p.together.wins + p.together.losses
	if n > 0 {
		out << tr.p('duo.together', n, {
			'rate': tr.percent(p.together.rate(), 0)
		})
	}
	if p.fit != .unknown {
		out << duo_role_text(p, role, tr)
	}
	out << duo_rank_name(p.rank, tr)
	return out
}
