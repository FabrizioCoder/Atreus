module commands

import i18n
import json2
import render
import riot
import stats
import time
import veyfert
import veyfert.discord

// /graph lp (#49): a player's LP over time, from the snapshots tracking records on every
// change (#42). Riot keeps no LP history, so the graph exists only for players a server
// follows with /track. The periods are the pages: 30 days, 90 days and the season (the
// current year, one ranked season since 2025). The only Riot call resolves a typed Riot ID.

pub enum GraphPeriod {
	d30     @[veyfert.Label: '30 days']
	d90     @[veyfert.Label: '90 days']
	season  @[veyfert.Label: 'Season']
}

const graph_periods = [GraphPeriod.d30, .d90, .season]

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'graph', description: 'Charts from what Atreus recorded')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('graph')]
pub struct GraphCommand {
	app &App
mut:
	lp GraphLp @[veyfert.Sub]
}

@[veyfert.Declare(name: 'lp', description: 'LP over time, from the history Atreus recorded')]
pub struct GraphLp {
	app &App
mut:
	riot_id ?string       @[veyfert.Desc: 'Riot ID, like Name#TAG; your linked account when left out'; veyfert.MaxLength: 64]
	region  ?Region       @[veyfert.Desc: 'The account server; the server default when left out']
	user    ?discord.User @[veyfert.Desc: 'Someone with a linked account']
	queue   ?BoardQueue   @[veyfert.Desc: 'Which queue; Solo/Duo when left out']
	period  ?GraphPeriod  @[veyfert.Desc: 'How far back; 90 days when left out']
	cd      Cooldown
}

// GraphArgs travel in the page state.
struct GraphArgs {
	platform  string
	game_name string
	tag_line  string
	puuid     string
	queue     string
}

fn (c GraphLp) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	t := app.profile_target(c.riot_id, c.region, c.user, info)!
	caller := info.user_id
	queue := (c.queue or { BoardQueue.solo }).queue_type()
	page := graph_periods.index(c.period or { GraphPeriod.d90 })
	app.deferred(mut ctx, 'graph', false, fn [app, t, caller, queue, page] (tr i18n.Translator) !veyfert.MessageOptions {
		p := app.resolve_target(t)!
		args := json2.encode(GraphArgs{
			platform:  p.platform
			game_name: p.game_name
			tag_line:  p.tag_line
			puuid:     p.puuid
			queue:     queue
		})
		shown := app.graph_page(args, page, false, tr)!
		return app.page_message('graph', args, caller, page, shown, tr)!
	})!
}

// period_start is where a period begins, ending at `now`.
fn period_start(p GraphPeriod, now time.Time) time.Time {
	return match p {
		.d30 { now.add_days(-30) }
		.d90 { now.add_days(-90) }
		.season { time.unix(time.new(year: now.year, month: 1, day: 1).unix()) }
	}
}

// graph_ticks are the labels under the plot: month starts, or four dates for a short period.
fn graph_ticks(from time.Time, to time.Time, tr i18n.Translator) []render.GraphTick {
	mut out := []render.GraphTick{}
	if to - from <= 45 * 24 * time.hour {
		step := (to.unix() - from.unix()) / 3
		for i in 0 .. 4 {
			t := time.unix(from.unix() + i * step)
			out << render.GraphTick{t.unix(), date_label(t, tr)}
		}
		return out
	}
	mut y := from.year
	mut m := from.month + 1
	for {
		if m > 12 {
			m = 1
			y++
		}
		t := time.new(year: y, month: m, day: 1)
		if t.unix() > to.unix() {
			break
		}
		out << render.GraphTick{t.unix(), tr.t('month.short.${m}', {})}
		m++
	}
	return out
}

// graph_bands are the tiers on the ladder line, Master and above as one band.
fn graph_bands(tr i18n.Translator) []render.GraphBand {
	mut out := []render.GraphBand{}
	for i, t in stats.divided_tiers {
		out << render.GraphBand{
			lo:    i * 400
			hi:    (i + 1) * 400
			tier:  t
			label: tr.t('tier.${t}', {})
		}
	}
	out << render.GraphBand{
		lo:    stats.apex_floor
		hi:    1e9
		tier:  'MASTER'
		label: tr.t('graph.apex', {})
	}
	return out
}

fn (a &App) graph_page(raw string, page int, fresh bool, tr i18n.Translator) !Page {
	args := json2.decode[GraphArgs](raw)!
	period := graph_periods[if page >= 0 && page < graph_periods.len { page } else { 1 }]
	now := time.now()
	from := period_start(period, now)
	mut snaps := a.snapshots
	h := stats.lp_history(snaps.history(args.puuid, args.queue, from)!)
	queue := tr.t(if args.queue == riot.queue_flex { 'queue.flex' } else { 'queue.solo' },
		{})
	labels := graph_periods.map(tr.t('graph.period.${it}', {}))
	riot_id := '${args.game_name}#${args.tag_line}'
	mut reg := a.tracking
	_, tracked := reg.account(args.puuid)!
	mut pills := []string{}
	mut points := []render.GraphPoint{}
	mut marks := []render.GraphMark{}
	mut peak := ''
	if h.points.len >= 2 {
		best := h.points[h.peak]
		peak = rank_name(best.tier, best.division, tr)
		pills = [
			tr.t('graph.net', {
				'lp': if h.net > 0 { '+${tr.int(h.net)}' } else { tr.int(h.net) }
			}),
			tr.t('graph.peak', {
				'rank': peak
			}),
			tr.p('graph.games', h.games, {}),
		]
		points = h.points.map(render.GraphPoint{it.at.unix(), it.value})
		marks = h.promotions.map(render.GraphMark{
			index: it
			label: rank_name(h.points[it].tier, h.points[it].division, tr)
		})
	}
	empty := if tracked {
		tr.t('graph.empty_tracked', {})
	} else {
		tr.t('graph.empty_untracked', {})
	}
	card := render.LpGraphCard{
		command: tr.t('graph.command', {})
		meta:    '${queue} · ${labels[graph_periods.index(period)]}'
		name:    args.game_name
		pills:   pills
		points:  points
		from:    from.unix()
		to:      now.unix()
		bands:   graph_bands(tr)
		peak:    peak
		marks:   marks
		ticks:   graph_ticks(from, now, tr)
		empty:   empty
		trace:   tr.t('graph.trace', {})
	}
	summary := if h.points.len >= 2 {
		tr.t('graph.summary', {
			'riot_id': riot_id
			'net':     pills[0]
			'peak':    peak
			'period':  labels[graph_periods.index(period)]
		})
	} else {
		'**${riot_id}** · ${empty}'
	}
	return Page{
		image:   card.render(a.card_renderer()!)!
		alt:     summary
		summary: summary
		labels:  labels
	}
}
