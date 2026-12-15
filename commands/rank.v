module commands

import i18n
import json2
import render
import riot
import veyfert
import veyfert.discord

// /rank (#30): rank, LP and win/loss of every queue, or of the one picked.

// League-v4 calls Arena CHERRY.
const queue_arena = 'CHERRY'

pub enum RankQueue {
	solo   @[veyfert.Label: 'Solo/Duo']
	flex   @[veyfert.Label: 'Flex']
	arena  @[veyfert.Label: 'Arena']
}

fn (q RankQueue) queue_type() string {
	return match q {
		.solo { riot.queue_solo }
		.flex { riot.queue_flex }
		.arena { queue_arena }
	}
}

fn (q RankQueue) key() string {
	return 'queue.${q}'
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'rank', description: 'Rank, LP and win rate of a player')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('rank')]
pub struct Rank {
	app &App
mut:
	riot_id ?string       @[veyfert.Desc: 'Riot ID, like Name#TAG; your linked account when left out'; veyfert.MaxLength: 64]
	region  ?Region       @[veyfert.Desc: 'The account server; the server default when left out']
	user    ?discord.User @[veyfert.Desc: 'Someone with a linked account']
	queue   ?RankQueue    @[veyfert.Desc: 'Only this queue']
	cd      Cooldown
}

struct RankArgs {
	platform  string
	game_name string
	tag_line  string
	puuid     string
	queue     string // '' for every queue
}

fn (c Rank) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	t := app.profile_target(c.riot_id, c.region, c.user, info)!
	caller := info.user_id
	queue := if q := c.queue { q.str() } else { '' }
	app.deferred(mut ctx, 'rank', false, fn [app, t, caller, queue] (tr i18n.Translator) !veyfert.MessageOptions {
		p := app.resolve_target(t)!
		args := json2.encode(RankArgs{
			platform:  p.platform
			game_name: p.game_name
			tag_line:  p.tag_line
			puuid:     p.puuid
			queue:     queue
		})
		page := app.rank_page(args, 0, false, tr)!
		return app.page_message('rank', args, caller, 0, page, tr)!
	})!
}

fn rank_queue_of(name string) ?RankQueue {
	return match name {
		'solo' { RankQueue.solo }
		'flex' { RankQueue.flex }
		'arena' { RankQueue.arena }
		else { none }
	}
}

fn (a &App) rank_page(raw string, _ int, fresh bool, tr i18n.Translator) !Page {
	args := json2.decode[RankArgs](raw)!
	p := region_of(args.platform) or { return error('rank: bad platform ${args.platform}') }
	mut rc := a.riot_client()!
	if fresh {
		rc.forget_player(p, args.puuid, args.game_name, args.tag_line)
	}
	entries := rc.league_entries(p, args.puuid)!
	// The splash is the top mastery champion; the same call /profile makes, so it is cached.
	mastery := rc.mastery_top(p, args.puuid, 30) or { []riot.Mastery{} }
	look := a.static_look(tr)
	entry_of := fn [entries] (q RankQueue) ?riot.LeagueEntry {
		for e in entries {
			if e.queue_type == q.queue_type() {
				return e
			}
		}
		return none
	}
	riot_id := '${args.game_name}#${args.tag_line}'
	picked := rank_queue_of(args.queue)
	hero_q := picked or { RankQueue.solo }
	mut others := []render.RankView{}
	if picked == none {
		for q in [RankQueue.flex, .arena] {
			others << rank_view(entry_of(q), q.key(), look, tr)
		}
	}
	hero := rank_view(entry_of(hero_q), hero_q.key(), look, tr)
	card := render.RankCard{
		command: card_command('rank', tr)
		meta:    tr.t('rank.meta', {
			'queue':  if picked == none { tr.t('rank.all', {}) } else { tr.t(hero_q.key(), {}) }
			'region': p.short()
		})
		trace:   tr.t(if picked == none { 'rank.trace_all' } else { 'rank.trace_one' }, {
			'riot_id': riot_id
		})
		splash:  look.splash(if mastery.len > 0 { mastery[0].champion_id } else { 0 })
		hero:    hero
		others:  others
		none:    '—'
	}
	r := a.card_renderer()!
	mut parts := []string{}
	for q in if picked == none { [RankQueue.solo, .flex, .arena] } else { [hero_q] } {
		parts << rank_text(entry_of(q), q.key(), tr)
	}
	return Page{
		image:   card.render(r)!
		alt:     tr.t('rank.alt', {
			'riot_id': riot_id
		})
		summary: '**${shown_id(args.game_name, args.tag_line)}** · ${p.short()} · ${parts.join(' · ')}'
		labels:  [tr.t('rank.tab', {})]
	}
}

// riot_rank is an account's standing in a queue, from Riot; its tier is '' when unranked.
fn (a &App) riot_rank(platform string, puuid string, queue string) !riot.LeagueEntry {
	p := riot.parse_platform(platform) or { return error('bad platform ${platform}') }
	mut rc := a.riot_client()!
	return rc.league_entries(p, puuid)!.filter(it.queue_type == queue)[0] or { riot.LeagueEntry{} }
}

// rank_text is one queue in the text line: 'Solo/Duo Emerald II 67 LP (54.6%)'.
fn rank_text(e ?riot.LeagueEntry, key string, tr i18n.Translator) string {
	queue := tr.t(key, {})
	entry := e or { return '${queue} ${tr.t('profile.unranked', {})}' }
	rate := tr.percent(f64(entry.wins) / f64(if entry.wins + entry.losses == 0 {
		1
	} else {
		entry.wins + entry.losses
	}), 1)
	return '${queue} ${rank_name(entry.tier, entry.rank, tr)} ${tr.int(entry.league_points)} LP (${rate})'
}
