module commands

import i18n
import input
import json2
import math
import obs
import render
import riot
import stats
import veyfert

// /scout (#50): a team from up to five Riot IDs, for Clash and customs. For each player: the
// Solo/Duo rank and their last ranked games (pool, role, tag), then three suggested bans.
// Calls are bounded: per player one account lookup, one league call, one or two lists of
// match IDs and at most `scout_games` matches, so at most 5 × (4 + scout_games) for the card,
// most of them cached. A player whose lookups fail is drawn as "no data" and counted.

const scout_games = 20
const scout_max = 5

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'scout', description: 'Scout a team from up to five Riot IDs')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('scout')]
pub struct ScoutCommand {
	app &App
mut:
	player_1 string  @[veyfert.Desc: 'A Riot ID, like Name#TAG'; veyfert.MaxLength: 64]
	player_2 ?string @[veyfert.Desc: 'A Riot ID, like Name#TAG'; veyfert.MaxLength: 64]
	player_3 ?string @[veyfert.Desc: 'A Riot ID, like Name#TAG'; veyfert.MaxLength: 64]
	player_4 ?string @[veyfert.Desc: 'A Riot ID, like Name#TAG'; veyfert.MaxLength: 64]
	player_5 ?string @[veyfert.Desc: 'A Riot ID, like Name#TAG'; veyfert.MaxLength: 64]
	team     ?string @[veyfert.Desc: 'The team name shown on the card'; veyfert.MaxLength: 40]
	region   ?Region @[veyfert.Desc: 'Their server; the server default when left out']
	cd       Cooldown
}

struct ScoutArgs {
	platform string
	players  []string // Name#TAG, as checked
	team     string
}

fn (c ScoutCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	mut ids := []string{}
	mut keys := []string{}
	for raw in [c.player_1, c.player_2 or { '' }, c.player_3 or { '' }, c.player_4 or { '' },
		c.player_5 or { '' }] {
		if raw.trim_space() == '' {
			continue
		}
		id := input.parse_riot_id(raw)!
		if id.key() !in keys {
			keys << id.key()
			ids << '${id.game_name}#${id.tag_line}'
		}
	}
	p := app.region_for(c.region, info) or {
		return UserError{
			key: 'link.region_needed'
		}
	}
	args := json2.encode(ScoutArgs{
		platform: p.str()
		players:  ids
		team:     (c.team or { '' }).trim_space()
	})
	caller := info.user_id
	app.deferred(mut ctx, 'scout', false, fn [app, args, caller] (tr i18n.Translator) !veyfert.MessageOptions {
		page := app.scout_page(args, 0, false, tr)!
		return app.page_message('scout', args, caller, 0, page, tr)!
	})!
}

// ScoutPlayer is what was found for one Riot ID.
struct ScoutPlayer {
	typed   string
	name    string
	found   bool // the account and the rank were read
	solo    ?riot.LeagueEntry
	games   []stats.Game // newest first
	partial bool         // some calls failed
}

fn (a &App) scout_player(p riot.Platform, typed string, count int) ScoutPlayer {
	id := input.parse_riot_id(typed) or {
		return ScoutPlayer{
			typed: typed
			name:  typed
		}
	}
	mut rc := a.riot_client() or {
		return ScoutPlayer{
			typed: typed
			name:  id.game_name
		}
	}
	acc := rc.account_by_riot_id(p, id.game_name, id.tag_line) or {
		a.log.debug('scout: account unavailable', obs.err_fields(err))
		return ScoutPlayer{
			typed: typed
			name:  id.game_name
		}
	}
	entries := rc.league_entries(p, acc.puuid) or {
		a.log.debug('scout: league unavailable', obs.err_fields(err))
		return ScoutPlayer{
			typed: typed
			name:  acc.game_name
		}
	}
	mut solo := ?riot.LeagueEntry(none)
	for e in entries {
		if e.queue_type == riot.queue_solo {
			solo = e
		}
	}
	mut partial := false
	mut ids := rc.match_ids(p, acc.puuid, count: count, kind: 'ranked') or {
		partial = true
		[]string{}
	}
	if ids.len == 0 && !partial {
		// No ranked games: their latest games of any kind.
		ids = rc.match_ids(p, acc.puuid, count: count) or {
			partial = true
			[]string{}
		}
	}
	matches, lost := rc.matches_by_id(ids, matches_at_once)
	if lost > 0 {
		partial = true
	}
	return ScoutPlayer{
		typed:   typed
		name:    acc.game_name
		found:   true
		solo:    solo
		games:   stats.games_of(acc.puuid, matches)
		partial: partial
	}
}

fn scout_tag(t stats.ScoutTag, tr i18n.Translator) (string, render.TagTone) {
	return match t {
		.no { '', render.TagTone.coral }
		.one_trick { tr.t('scout.tag.one_trick', {}), render.TagTone.coral }
		.streak { tr.t('scout.tag.streak', {}), render.TagTone.green }
		.aggressive { tr.t('scout.tag.aggressive', {}), render.TagTone.violet }
	}
}

fn (a &App) scout_page(raw string, page int, fresh bool, tr i18n.Translator) !Page {
	args := json2.decode[ScoutArgs](raw)!
	p := region_of(args.platform) or { return error('scout: bad platform ${args.platform}') }
	mut players := []ScoutPlayer{}
	for typed in args.players#[..scout_max] {
		players << a.scout_player(p, typed, scout_games)
	}
	reads := players.map(stats.scout_read(it.games))
	look := a.static_look(tr)
	// Rows by role: top to support, then players without one.
	mut order := []int{len: players.len, init: index}
	order.sort_with_compare(fn [reads] (x &int, y &int) int {
		rx := stats.scout_roles.index(reads[*x].role)
		ry := stats.scout_roles.index(reads[*y].role)
		kx := if rx < 0 { 99 } else { rx }
		ky := if ry < 0 { 99 } else { ry }
		return if kx != ky { kx - ky } else { *x - *y }
	})
	mut rows := []render.ScoutRow{}
	mut ladder := []f64{}
	mut games := 0
	mut wins := 0
	mut incomplete := 0
	for i in order {
		pl := players[i]
		r := reads[i]
		if !pl.found || pl.partial {
			incomplete++
		}
		if !pl.found {
			rows << render.ScoutRow{
				role:    ''
				name:    pl.name
				missing: tr.t('scout.no_data', {})
			}
			continue
		}
		games += r.games
		wins += r.wins
		mut rank := tr.t('scout.unranked', {})
		mut emblem := ''
		if e := pl.solo {
			rank = short_rank(e, tr)
			emblem = look.emblem(e.tier)
			if v := stats.ladder_value(e.tier, e.rank, e.league_points) {
				ladder << v
			}
		}
		tag, tone := scout_tag(r.tag, tr)
		rows << render.ScoutRow{
			role:    if r.role != '' { tr.t('role.${r.role}', {}) } else { '' }
			name:    pl.name
			emblem:  emblem
			rank:    rank
			squares: r.pool.map(look.square(it.champion))
			games:   r.pool.map(it.games.str()).join(' · ')
			tag:     tag
			tone:    tone
		}
	}
	mut bans := []render.ScoutBan{}
	for b in stats.suggest_bans(reads, 3) {
		reason := match b.reason {
			.one_trick {
				tr.t('scout.ban.one_trick', {
					'games': tr.p('scout.games', b.games, {})
					'rate':  tr.percent(f64(b.wins) / f64(math.max(b.games, 1)), 0)
				})
			}
			.streak {
				tr.t('scout.ban.streak', {
					'n': tr.int(b.streak)
				})
			}
			.main {
				tr.t('scout.ban.main', {
					'name': players[b.player].name
				})
			}
		}
		bans << render.ScoutBan{
			square: look.square(b.champion)
			reason: reason
		}
	}
	average := if ladder.len > 0 {
		mut sum := 0.0
		for v in ladder {
			sum += v
		}
		mean := sum / ladder.len
		t, d := stats.ladder_tier(mean)
		rank_name(t, d, tr)
	} else {
		tr.t('scout.unranked', {})
	}
	rate := if games > 0 { tr.percent(f64(wins) / games, 0) } else { '—' }
	title := if args.team != '' { args.team } else { tr.t('scout.title', {}) }
	sub := tr.t('scout.sub', {
		'rank': average
		'rate': rate
		'n':    scout_games.str()
	})
	mut trace := tr.t('scout.trace', {
		'ids': tr.int(players.len)
		'n':   scout_games.str()
	})
	if incomplete > 0 {
		trace += ' · ' + tr.p('scout.incomplete', incomplete, {})
	}
	card := render.ScoutCard{
		command:   card_command('scout', tr)
		meta:      tr.p('scout.meta', players.len, {
			'region': p.short()
		})
		title:     title
		sub:       sub
		headers:   [tr.t('scout.head.player', {}), tr.t('scout.head.rank', {}),
			tr.t('scout.head.pool', {}), tr.t('scout.head.tag', {})]
		rows:      rows
		ban_label: tr.t('scout.bans', {})
		bans:      bans
		trace:     trace
	}
	summary := '**${input.escape_markdown(title)}** · ${sub}' + if incomplete > 0 {
		' · ' + tr.p('scout.incomplete', incomplete, {})
	} else {
		''
	}
	return Page{
		image:   card.render(a.card_renderer()!)!
		alt:     summary
		summary: summary
		labels:  [title]
	}
}
