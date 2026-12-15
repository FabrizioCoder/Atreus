module commands

import i18n
import input
import json2
import math
import render
import stats
import veyfert

// /teams (#51): balanced 5v5 teams for a custom game. Each of the ten players is a member with
// a linked account or a Riot ID, optionally followed by the roles they want ('Ana#LAN mid/top',
// '@Beto adc'). A player's score is their Solo/Duo place on the ladder moved by their form in
// their last `teams_games` ranked games; `stats.balance` splits the ten. The card says why the
// split is fair (the difference, the totals, the roles), the same input gives the same teams,
// and the menu under the card shows the next best splits. Calls: per player one account
// lookup, one league call, one or two lists of match IDs and at most `teams_games` matches,
// the same bound as two /scout cards, most of them cached.

const teams_games = 10
const teams_splits = 5
const teams_close = 0.05 // a difference up to 5% shows green
const teams_default_ladder = 1200.0 // Gold IV, when nobody in the lobby is ranked

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'teams', description: 'Balanced 5v5 teams for a custom game from ten players')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('teams')]
pub struct TeamsCommand {
	app &App
mut:
	player_1  string  @[veyfert.Desc: '@member or Name#TAG, then roles if any: Ana#LAN mid/top'; veyfert.MaxLength: 100]
	player_2  string  @[veyfert.Desc: '@member or Name#TAG, then roles if any: Ana#LAN mid/top'; veyfert.MaxLength: 100]
	player_3  string  @[veyfert.Desc: '@member or Name#TAG, then roles if any: Ana#LAN mid/top'; veyfert.MaxLength: 100]
	player_4  string  @[veyfert.Desc: '@member or Name#TAG, then roles if any: Ana#LAN mid/top'; veyfert.MaxLength: 100]
	player_5  string  @[veyfert.Desc: '@member or Name#TAG, then roles if any: Ana#LAN mid/top'; veyfert.MaxLength: 100]
	player_6  string  @[veyfert.Desc: '@member or Name#TAG, then roles if any: Ana#LAN mid/top'; veyfert.MaxLength: 100]
	player_7  string  @[veyfert.Desc: '@member or Name#TAG, then roles if any: Ana#LAN mid/top'; veyfert.MaxLength: 100]
	player_8  string  @[veyfert.Desc: '@member or Name#TAG, then roles if any: Ana#LAN mid/top'; veyfert.MaxLength: 100]
	player_9  string  @[veyfert.Desc: '@member or Name#TAG, then roles if any: Ana#LAN mid/top'; veyfert.MaxLength: 100]
	player_10 string  @[veyfert.Desc: '@member or Name#TAG, then roles if any: Ana#LAN mid/top'; veyfert.MaxLength: 100]
	region    ?Region @[veyfert.Desc: 'Server of the Riot IDs typed; the server default when left out']
	cd        Cooldown
}

// TeamsEntry is one player, as checked.
struct TeamsEntry {
	platform string
	riot_id  string   // Name#TAG
	prefs    []string // stats.scout_roles, in order; empty for any role
	you      bool     // the caller
}

struct TeamsArgs {
	players []TeamsEntry
}

// TeamEntryText is one player option as typed.
struct TeamEntryText {
	member u64 // a mention; 0 for a Riot ID
	id     input.RiotId
	prefs  []string
}

const role_words = {
	'top':        'TOP'
	'jungle':     'JUNGLE'
	'jungla':     'JUNGLE'
	'jungler':    'JUNGLE'
	'jg':         'JUNGLE'
	'jng':        'JUNGLE'
	'mid':        'MIDDLE'
	'middle':     'MIDDLE'
	'medio':      'MIDDLE'
	'adc':        'BOTTOM'
	'bot':        'BOTTOM'
	'bottom':     'BOTTOM'
	'carry':      'BOTTOM'
	'tirador':    'BOTTOM'
	'support':    'UTILITY'
	'supp':       'UTILITY'
	'sup':        'UTILITY'
	'soporte':    'UTILITY'
	'fill':       ''
	'any':        ''
	'cualquiera': ''
}

// parse_roles reads 'mid/top', 'adc, sup' or 'fill'. Any role, or none typed, is empty.
fn parse_roles(text string) ![]string {
	mut out := []string{}
	mut any := false
	for word in text.to_lower().replace_each(['/', ' ', ',', ' ']).fields() {
		role := role_words[word] or {
			return UserError{
				key:  'teams.bad_role'
				args: {
					'word': input.escape_markdown(word)
				}
			}
		}
		if role == '' {
			any = true
		} else if role !in out {
			out << role
		}
	}
	return if any { []string{} } else { out }
}

// parse_team_entry reads '<@123> adc' or 'Sombra Arcana#LAN mid/top'. A Riot ID's tag has no
// spaces, so whatever follows it is roles.
fn parse_team_entry(raw string) !TeamEntryText {
	text := raw.trim_space()
	if text.starts_with('<@') {
		end := text.index('>') or { -1 }
		digits := if end > 0 { text[2..end].trim_left('!') } else { '' }
		if digits == '' || !digits.bytes().all(it.is_digit()) {
			return UserError{
				key:  'teams.bad_player'
				args: {
					'text': input.escape_markdown(text)
				}
			}
		}
		return TeamEntryText{
			member: digits.u64()
			prefs:  parse_roles(text[end + 1..])!
		}
	}
	mut who := text
	mut rest := ''
	hash := text.index('#') or { -1 }
	if hash >= 0 {
		space := text[hash..].index_any(' \t')
		if space >= 0 {
			who = text[..hash + space]
			rest = text[hash + space..]
		}
	}
	return TeamEntryText{
		id:    input.parse_riot_id(who)!
		prefs: parse_roles(rest)!
	}
}

fn (c TeamsCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	entries := app.team_entries([c.player_1, c.player_2, c.player_3, c.player_4, c.player_5,
		c.player_6, c.player_7, c.player_8, c.player_9, c.player_10], c.region, info)!
	args := json2.encode(TeamsArgs{
		players: entries
	})
	owner := info.user_id
	app.deferred(mut ctx, 'teams', false, fn [app, args, owner] (tr i18n.Translator) !veyfert.MessageOptions {
		page := app.teams_page(args, 0, false, tr)!
		return app.page_message('teams', args, owner, 0, page, tr)!
	})!
}

// team_entries checks the players typed: a member stands for their primary linked account, a
// Riot ID for itself in the region chosen or the server's default. Nobody may appear twice.
fn (a &App) team_entries(raws []string, r ?Region, info InteractionInfo) ![]TeamsEntry {
	caller := info.user_id.u64()
	mut accounts := a.accounts
	mine := accounts.accounts(caller)!
	mut entries := []TeamsEntry{}
	mut keys := []string{}
	for n, raw in raws {
		e := parse_team_entry(raw)!
		mut id := e.id
		mut platform := ''
		mut you := false
		if e.member != 0 {
			linked := accounts.accounts(e.member)!
			if linked.len == 0 {
				return UserError{
					key:  'teams.not_linked'
					args: {
						'n': (n + 1).str()
					}
				}
			}
			id = input.RiotId{linked[0].game_name, linked[0].tag_line}
			platform = linked[0].platform
			you = e.member == caller
		} else {
			p := a.region_for(r, info) or {
				return UserError{
					key: 'link.region_needed'
				}
			}
			platform = p.str()
			you = mine.len > 0 && input.RiotId{mine[0].game_name, mine[0].tag_line}.key() == id.key()
		}
		if id.key() in keys {
			return UserError{
				key:  'teams.twice'
				args: {
					'name': input.escape_markdown(id.game_name)
				}
			}
		}
		keys << id.key()
		entries << TeamsEntry{
			platform: platform
			riot_id:  '${id.game_name}#${id.tag_line}'
			prefs:    e.prefs
			you:      you
		}
	}
	return entries
}

fn (a &App) teams_page(raw string, page int, fresh bool, tr i18n.Translator) !Page {
	args := json2.decode[TeamsArgs](raw)!
	if args.players.len != 2 * stats.team_size {
		return error('teams: ${args.players.len} players')
	}
	mut found := []ScoutPlayer{}
	for e in args.players {
		p := region_of(e.platform) or { return error('teams: bad platform ${e.platform}') }
		found << a.scout_player(p, e.riot_id, teams_games)
	}
	// Ranked players are placed on the ladder; the rest get the lobby's median.
	mut ladder := []f64{len: found.len, init: -1.0}
	mut known := []f64{}
	for i, pl in found {
		if e := pl.solo {
			if v := stats.ladder_value(e.tier, e.rank, e.league_points) {
				ladder[i] = v
				known << v
			}
		}
	}
	known.sort()
	median := if known.len > 0 { known[known.len / 2] } else { teams_default_ladder }
	mut players := []stats.TeamPlayer{}
	for i, pl in found {
		recent := pl.games#[..teams_games]
		wins := recent.filter(it.win).len
		base := if ladder[i] >= 0 { ladder[i] } else { median }
		players << stats.TeamPlayer{
			score: math.round(stats.team_score(base, wins, recent.len, teams_games))
			prefs: args.players[i].prefs
		}
	}
	splits := stats.balance(players, teams_splits)
	if splits.len == 0 {
		return error('teams: no split')
	}
	sp := splits[if page >= 0 && page < splits.len { page } else { 0 }]
	look := a.static_look(tr)
	mut columns := []render.TeamColumn{}
	mut names := []string{}
	for t, team in sp.teams {
		mut rows := []render.TeamRow{}
		for pi in team {
			pl := found[pi]
			rows << render.TeamRow{
				role:   tr.t('role.${sp.roles[pi]}', {})
				name:   pl.name
				emblem: if e := pl.solo { look.emblem(e.tier) } else { '' }
				score:  tr.int(int(players[pi].score))
				you:    args.players[pi].you
			}
		}
		label := tr.t('teams.team', {
			'n': tr.int(t + 1)
		})
		names << '${label}: ' + rows.map('${it.role} ${it.name}').join(', ')
		columns << render.TeamColumn{
			label: label
			total: tr.int(int(sp.totals[t]))
			rows:  rows
		}
	}
	// Why the split is fair: the roles, then the players scored without a rank.
	mut why := []string{}
	if args.players.all(it.prefs.len == 0) {
		why << tr.t('teams.roles_free', {})
	} else {
		why << tr.t('teams.roles', {
			'ok': tr.int(sp.satisfied())
			'n':  tr.int(players.len)
		})
		for pi in sp.off#[..2] {
			why << tr.t('teams.asked', {
				'name': found[pi].name
				'role': tr.t('role.${args.players[pi].prefs[0]}', {})
			})
		}
		if sp.off.len > 2 {
			why << tr.p('teams.more_off', sp.off.len - 2, {})
		}
	}
	if found.len > known.len {
		why << tr.p('teams.estimated', found.len - known.len, {})
	}
	title := tr.t('teams.title', {})
	pill := tr.t('teams.diff', {
		'pct': tr.percent(sp.diff, 1)
	})
	card := render.TeamsCard{
		command: card_command('teams', tr)
		meta:    tr.p('teams.meta', found.len, {})
		title:   title
		pill:    pill
		close:   sp.diff <= teams_close
		columns: columns
		why:     why.join(' · ')
		trace:   tr.t('teams.trace', {
			'n': teams_games.str()
		})
	}
	summary := '**${title}** · ${pill} · ${columns.map('${it.label} ${it.total}').join(' · ')} · ${why[0]}'
	mut labels := []string{}
	for i in 0 .. splits.len {
		labels << if i == 0 {
			tr.t('teams.best', {})
		} else {
			tr.t('teams.option', {
				'n': tr.int(i + 1)
			})
		}
	}
	return Page{
		image:   card.render(a.card_renderer()!)!
		alt:     '${summary} · ${names.join(' · ')}'
		summary: summary
		labels:  labels
	}
}
