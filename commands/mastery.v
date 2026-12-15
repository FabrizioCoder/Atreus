module commands

import i18n
import json2
import math
import render
import riot
import stats
import time
import veyfert
import veyfert.discord

// /mastery and /lastplayed (#34): a player's top 10 champions by mastery, and when they last
// played one champion. Mastery comes from champion-mastery-v4; the last game with a champion is
// searched in the player's recent matches, which /profile and /history share in the cache.

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'mastery', description: 'A player’s top champions by mastery')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('mastery')]
pub struct MasteryCommand {
	app &App
mut:
	riot_id ?string       @[veyfert.Desc: 'Riot ID, like Name#TAG; your linked account when left out'; veyfert.MaxLength: 64]
	region  ?Region       @[veyfert.Desc: 'The account server; the server default when left out']
	user    ?discord.User @[veyfert.Desc: 'Someone with a linked account']
	cd      Cooldown
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'lastplayed', description: 'When a player last played a champion')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('lastplayed')]
pub struct LastPlayedCommand {
	app &App
mut:
	champion string        @[veyfert.Autocomplete; veyfert.Desc: 'The champion'; veyfert.MaxLength: 40]
	riot_id  ?string       @[veyfert.Desc: 'Riot ID, like Name#TAG; your linked account when left out'; veyfert.MaxLength: 64]
	region   ?Region       @[veyfert.Desc: 'The account server; the server default when left out']
	user     ?discord.User @[veyfert.Desc: 'Someone with a linked account']
	cd       Cooldown
}

// How many recent games /lastplayed searches for the last game with a champion.
const lastplayed_games = 20

struct LastPlayedArgs {
	player   ProfileArgs
	champion int
}

fn (c MasteryCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	t := app.profile_target(c.riot_id, c.region, c.user, info)!
	caller := info.user_id
	app.deferred(mut ctx, 'mastery', false, fn [app, t, caller] (tr i18n.Translator) !veyfert.MessageOptions {
		args := json2.encode(app.resolve_target(t)!)
		return app.page_message('mastery', args, caller, 0, app.mastery_page(args, 0, false,
			tr)!, tr)!
	})!
}

fn (c LastPlayedCommand) autocomplete(mut ctx veyfert.AutocompleteContext) ! {
	ctx.respond(c.app.champion_choices(ctx.interaction.locale or { '' }, ctx.value))!
}

fn (c LastPlayedCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	tr0 := app.translator(info)
	champion := app.champion_number(c.champion, tr0)!
	t := app.profile_target(c.riot_id, c.region, c.user, info)!
	caller := info.user_id
	app.deferred(mut ctx, 'lastplayed', false, fn [app, t, caller, champion] (tr i18n.Translator) !veyfert.MessageOptions {
		args := json2.encode(LastPlayedArgs{
			player:   app.resolve_target(t)!
			champion: champion
		})
		return app.page_message('lastplayed', args, caller, 0, app.lastplayed_page(args, 0,
			false, tr)!, tr)!
	})!
}

// long_ago is a relative time in words: 'hace 3 h', '23 days ago', '2 months ago'.
fn long_ago(dur time.Duration, tr i18n.Translator) string {
	day := 24 * time.hour
	span := if dur < day {
		ago(dur, tr)
	} else if dur < 30 * day {
		tr.p('time.days', i64(dur / day), {})
	} else if dur < 365 * day {
		tr.p('time.months', i64(dur / (30 * day)), {})
	} else {
		tr.p('time.years', i64(dur / (365 * day)), {})
	}
	return tr.t('time.ago', {
		'time': span
	})
}

fn played_at(ms i64) time.Time {
	return time.unix_milli(ms)
}

// mastery_progress is how far a champion is toward its next level, 0–1.
fn mastery_progress(m riot.Mastery) f64 {
	total := m.points_since_last_level + m.points_until_next_level
	if total <= 0 {
		return 1
	}
	return math.max(0, math.min(1, f64(m.points_since_last_level) / f64(total)))
}

fn (a &App) mastery_page(raw string, _ int, fresh bool, tr i18n.Translator) !Page {
	args := json2.decode[ProfileArgs](raw)!
	p := region_of(args.platform) or { return error('mastery: bad platform ${args.platform}') }
	mut rc := a.riot_client()!
	if fresh {
		rc.forget_player(p, args.puuid, args.game_name, args.tag_line)
	}
	mut all := rc.mastery_all(p, args.puuid)!
	all.sort(a.champion_points > b.champion_points)
	riot_id := shown_id(args.game_name, args.tag_line)
	if all.len == 0 {
		return UserError{
			key:  'mastery.none'
			args: {
				'riot_id': riot_id
			}
		}
	}
	score := rc.mastery_score(p, args.puuid) or { stats_sum_levels(all) }
	look := a.static_look(tr)
	now := time.now()
	top := all[0]
	rows := all#[1..10].map(render.MasteryRow{
		square:   look.square(it.champion_id)
		name:     look.champion_name(it.champion_id, '')
		points:   tr.int(it.champion_points)
		level:    'M${it.champion_level}'
		progress: mastery_progress(it)
		last:     if it.last_play_time > 0 {
			long_ago(now - played_at(it.last_play_time), tr)
		} else {
			''
		}
	})
	first := look.champion_name(top.champion_id, '')
	card := render.MasteryCard{
		command: card_command('mastery', tr)
		trace:   tr.t('mastery.trace', {
			'riot_id': '${args.game_name}#${args.tag_line}'
		})
		splash:  look.splash(top.champion_id)
		name:    first
		level:   tr.t('mastery.level', {
			'level': top.champion_level.str()
		})
		points:  tr.int(top.champion_points)
		unit:    tr.t('mastery.points', {})
		headers: ['#', tr.t('mastery.col.champion', {}), tr.t('mastery.col.level', {}),
			tr.t('mastery.col.last', {})]
		rows:    rows
		total:   tr.p('mastery.total', all.len, {
			'score': tr.int(score)
		})
	}
	mut names := [first]
	names << rows.map(it.name)
	return Page{
		image:   card.render(a.card_renderer()!)!
		alt:     tr.t('mastery.alt', {
			'riot_id': riot_id
			'list':    names.join(', ')
		})
		summary: tr.t('mastery.summary', {
			'riot_id':  riot_id
			'champion': first
			'level':    top.champion_level.str()
			'points':   tr.int(top.champion_points)
		})
		labels:  [tr.t('mastery.tab', {})]
	}
}

fn stats_sum_levels(all []riot.Mastery) int {
	mut n := 0
	for m in all {
		n += m.champion_level
	}
	return n
}

fn (a &App) lastplayed_page(raw string, _ int, fresh bool, tr i18n.Translator) !Page {
	args := json2.decode[LastPlayedArgs](raw)!
	pa := args.player
	p := region_of(pa.platform) or { return error('lastplayed: bad platform ${pa.platform}') }
	mut rc := a.riot_client()!
	if fresh {
		rc.forget_player(p, pa.puuid, pa.game_name, pa.tag_line)
	}
	look := a.static_look(tr)
	name := look.champion_name(args.champion, '')
	riot_id := shown_id(pa.game_name, pa.tag_line)
	m := rc.mastery_champion(p, pa.puuid, args.champion) or {
		if !riot.is_not_found(err) {
			return err
		}
		riot.Mastery{}
	}
	trace := tr.t('lastplayed.trace', {
		'riot_id': '${pa.game_name}#${pa.tag_line}'
		'games':   lastplayed_games.str()
	})
	base := render.LastPlayedCard{
		command: card_command('lastplayed', tr)
		trace:   trace
		splash:  look.splash(args.champion)
		square:  look.square(args.champion)
		name:    name
		label:   tr.t('lastplayed.label', {})
	}
	if m.last_play_time == 0 {
		card := render.LastPlayedCard{
			...base
			sub:   tr.t('lastplayed.no_mastery', {})
			hero:  tr.t('lastplayed.never', {})
			never: true
		}
		return Page{
			image:   card.render(a.card_renderer()!)!
			alt:     tr.t('lastplayed.never_alt', {
				'riot_id':  riot_id
				'champion': name
			})
			summary: tr.t('lastplayed.never_summary', {
				'riot_id':  riot_id
				'champion': name
			})
			labels:  [tr.t('lastplayed.tab', {})]
		}
	}
	// The card shows the date: the message above it carries Discord's relative time, which
	// rounds differently ('2 years ago' for 18 months), so a relative time here could disagree.
	at := played_at(m.last_play_time)
	when := '${at.day} ${tr.t('month.short.${at.month}', {})} ${at.year}'
	// The last game with the champion, among the recent games other commands also read.
	ids := rc.match_ids(p, pa.puuid, count: lastplayed_games) or { []string{} }
	found, _ := rc.matches_by_id(ids, matches_at_once)
	games := stats.games_of(pa.puuid, found)
	with := games.filter(it.champion == args.champion)
	mut card := render.LastPlayedCard{
		...base
		sub:  tr.t('lastplayed.sub', {
			'level':  m.champion_level.str()
			'points': tr.int(m.champion_points)
		})
		hero: when
	}
	if with.len > 0 {
		g := with[0]
		card = render.LastPlayedCard{
			...card
			has_game: true
			win:      g.win
			result:   game_result(g, tr)
			game_sub: '${queue_name(g.queue, tr)} · ${g.ended.day} ${tr.t('month.short.${g.ended.month}', {})}'
			kda:      '${g.kills}/${g.deaths}/${g.assists}'
			count:    tr.p('lastplayed.count', with.len, {
				'games': games.len.str()
			})
		}
	}
	return Page{
		image:   card.render(a.card_renderer()!)!
		alt:     tr.t('lastplayed.alt', {
			'riot_id':  riot_id
			'champion': name
			'when':     when
		})
		summary: tr.t('lastplayed.summary', {
			'riot_id':  riot_id
			'champion': name
			'time':     '<t:${m.last_play_time / 1000}:R>'
		})
		labels:  [tr.t('lastplayed.tab', {})]
	}
}
