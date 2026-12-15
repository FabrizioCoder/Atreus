module commands

import i18n
import json2
import render
import stats
import store
import veyfert

// The statistics commands (#56, #57): /tierlist, /best, /bans, /build, /counters and
// /synergies, read from Atreus' own aggregates (#55, docs/stats.md) without Riot calls. They
// read the newest patch with enough matches for the bracket asked for (stats.pick_patch), and
// every card names the patch, the bracket and the sample. A champion, matchup or build choice
// under the minimum sample is not shown; the card says how many were left out, or the command
// answers that there are not enough games yet.

pub enum StatRole {
	top      @[veyfert.Label: 'Top']
	jungle   @[veyfert.Label: 'Jungle']
	mid      @[veyfert.Label: 'Mid']
	adc      @[veyfert.Label: 'ADC']
	support  @[veyfert.Label: 'Support']
}

fn (r StatRole) code() string {
	return stats.stat_roles[int(r)]
}

pub enum StatBracket {
	all      @[veyfert.Label: 'All ranks']
	emerald  @[veyfert.Label: 'Emerald and above']
	master   @[veyfert.Label: 'Master and above']
}

fn (b StatBracket) min() int {
	return store.stat_brackets[int(b)]
}

struct StatArgs {
	bracket  int    // a minimum tier of store.stat_brackets
	role     string // '' for the champion's main role
	champion int
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'tierlist', description: 'Tier list by role from ranked Solo/Duo games')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('tierlist')]
pub struct TierlistCommand {
	app &App
mut:
	role    ?StatRole    @[veyfert.Desc: 'The role shown first; Top when left out']
	bracket ?StatBracket @[veyfert.Desc: 'Ranks counted; every rank when left out']
	cd      Cooldown
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'best', description: 'The five strongest champions of a role')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('best')]
pub struct BestCommand {
	app &App
mut:
	role    StatRole     @[veyfert.Desc: 'The role']
	bracket ?StatBracket @[veyfert.Desc: 'Ranks counted; every rank when left out']
	cd      Cooldown
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'bans', description: 'The ten most banned champions')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('bans')]
pub struct BansCommand {
	app &App
mut:
	bracket ?StatBracket @[veyfert.Desc: 'Ranks counted; every rank when left out']
	cd      Cooldown
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'build', description: 'Build, runes, skill order and matchups of a champion')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('build')]
pub struct BuildCommand {
	app &App
mut:
	champion string       @[veyfert.Autocomplete; veyfert.Desc: 'The champion'; veyfert.MaxLength: 40]
	role     ?StatRole    @[veyfert.Desc: 'The role; the one the champion is played in most when left out']
	bracket  ?StatBracket @[veyfert.Desc: 'Ranks counted; every rank when left out']
	cd       Cooldown
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'counters', description: 'The lane opponents a champion wins and loses against most')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('counters')]
pub struct CountersCommand {
	app &App
mut:
	champion string       @[veyfert.Autocomplete; veyfert.Desc: 'The champion'; veyfert.MaxLength: 40]
	role     ?StatRole    @[veyfert.Desc: 'The role; the one the champion is played in most when left out']
	bracket  ?StatBracket @[veyfert.Desc: 'Ranks counted; every rank when left out']
	cd       Cooldown
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'synergies', description: 'The duo partners a champion wins most and least with')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('synergies')]
pub struct SynergiesCommand {
	app &App
mut:
	champion string       @[veyfert.Autocomplete; veyfert.Desc: 'The champion'; veyfert.MaxLength: 40]
	role     ?StatRole    @[veyfert.Desc: 'The role; the one the champion is played in most when left out']
	bracket  ?StatBracket @[veyfert.Desc: 'Ranks counted; every rank when left out']
	cd       Cooldown
}

fn bracket_of(b ?StatBracket) int {
	return (b or { StatBracket.all }).min()
}

fn role_of(r ?StatRole) string {
	if role := r {
		return role.code()
	}
	return ''
}

// stat_command answers a statistics command: page `page` of `command` for `args`.
fn stat_command(mut ctx veyfert.CommandContext, app &App, command string, args StatArgs, typed string, page int) ! {
	caller := info_of(ctx).user_id
	app.deferred(mut ctx, command, false, fn [app, command, args, typed, caller, page] (tr i18n.Translator) !veyfert.MessageOptions {
		mut a := args
		if typed != '' {
			a = StatArgs{
				...args
				champion: app.champion_number(typed, tr)!
			}
		}
		raw := json2.encode(a)
		render_page := app.pagers[command] or { return error('${command}: no pager') }
		return app.page_message(command, raw, caller, page, render_page(raw, page, false,
			tr)!, tr)!
	})!
}

fn (c TierlistCommand) run(mut ctx veyfert.CommandContext) ! {
	page := if r := c.role { int(r) } else { 0 }
	stat_command(mut ctx, c.app, 'tierlist', StatArgs{ bracket: bracket_of(c.bracket) }, '',
		page)!
}

fn (c BestCommand) run(mut ctx veyfert.CommandContext) ! {
	stat_command(mut ctx, c.app, 'best', StatArgs{
		bracket: bracket_of(c.bracket)
		role:    c.role.code()
	}, '', 0)!
}

fn (c BansCommand) run(mut ctx veyfert.CommandContext) ! {
	stat_command(mut ctx, c.app, 'bans', StatArgs{ bracket: bracket_of(c.bracket) }, '',
		0)!
}

fn (c BuildCommand) autocomplete(mut ctx veyfert.AutocompleteContext) ! {
	ctx.respond(c.app.champion_choices(ctx.interaction.locale or { '' }, ctx.value))!
}

fn (c BuildCommand) run(mut ctx veyfert.CommandContext) ! {
	stat_command(mut ctx, c.app, 'build', StatArgs{
		bracket: bracket_of(c.bracket)
		role:    role_of(c.role)
	}, c.champion, 0)!
}

fn (c CountersCommand) autocomplete(mut ctx veyfert.AutocompleteContext) ! {
	ctx.respond(c.app.champion_choices(ctx.interaction.locale or { '' }, ctx.value))!
}

fn (c CountersCommand) run(mut ctx veyfert.CommandContext) ! {
	stat_command(mut ctx, c.app, 'counters', StatArgs{
		bracket: bracket_of(c.bracket)
		role:    role_of(c.role)
	}, c.champion, 0)!
}

fn (c SynergiesCommand) autocomplete(mut ctx veyfert.AutocompleteContext) ! {
	ctx.respond(c.app.champion_choices(ctx.interaction.locale or { '' }, ctx.value))!
}

fn (c SynergiesCommand) run(mut ctx veyfert.CommandContext) ! {
	stat_command(mut ctx, c.app, 'synergies', StatArgs{
		bracket: bracket_of(c.bracket)
		role:    role_of(c.role)
	}, c.champion, 0)!
}

// StatView is the patch the statistics commands read for a bracket, or two patches added up.
struct StatView {
	patch     string   // '' before anything was aggregated; '16.23 + 16.24' for two
	patches   []string // the patches read, the older first
	bracket   int
	matches   int
	champions []store.ChampionStat
	bans      []store.BanStat
	newer     string // the current patch, when this older one answers because that one has too few games
}

// stat_view is the patch that stats.pick_patch chooses.
fn (a &App) stat_view(bracket int) !StatView {
	mut st := a.statistics
	total := stats.pick_patch(st.patches()!, bracket) or {
		return StatView{
			bracket: bracket
		}
	}
	return a.view_of(total, '')!
}

fn (a &App) view_of(total store.StatTotal, newer string) !StatView {
	mut st := a.statistics
	return StatView{
		patch:     total.patch
		patches:   [total.patch]
		bracket:   total.bracket
		matches:   total.matches
		champions: st.champions(total.patch, total.bracket)!
		bans:      st.bans(total.patch, total.bracket)!
		newer:     newer
	}
}

// stat_views are the patches to try, the preferred one first; never empty.
fn (a &App) stat_views(bracket int) ![]StatView {
	mut st := a.statistics
	totals := stats.patches_to_read(st.patches()!, bracket)
	if totals.len == 0 {
		return [StatView{
			bracket: bracket
		}]
	}
	mut out := []StatView{}
	for i, t in totals {
		out << a.view_of(t, if i > 0 { totals[0].patch } else { '' })!
	}
	return out
}

// pairs_view adds up the two newest patches with enough matches, for matchups and duos. It leaves
// the bans out.
fn (a &App) pairs_view(bracket int) !StatView {
	views := a.stat_views(bracket)!
	if views.len < 2 {
		return views[0]
	}
	mut two := views[..2].clone()
	if store.patch_less(two[1].patch, two[0].patch) {
		two.reverse_in_place()
	}
	return StatView{
		patch:     '${two[0].patch} + ${two[1].patch}'
		patches:   two.map(it.patch)
		bracket:   bracket
		matches:   two[0].matches + two[1].matches
		champions: stats.add_champions(two.map(it.champions))
	}
}

// role_view is the tier list of a role, from the first patch that ranks enough champions, or
// else the one that ranks the most.
fn (a &App) role_view(bracket int, role string) !(StatView, stats.RoleList) {
	views := a.stat_views(bracket)!
	lists := views.map(stats.role_list(it.champions, it.bans, it.matches, role))
	mut best := 0
	for i, l in lists {
		if l.ranked.len >= stats.min_ranked_champions {
			return views[i], l
		}
		if l.ranked.len > lists[best].ranked.len {
			best = i
		}
	}
	return views[best], lists[best]
}

// older_note says why an older patch answers; '' when the current one does.
fn older_note(v StatView, tr i18n.Translator) string {
	return if v.newer == '' {
		''
	} else {
		tr.t('stats.older_patch', {
			'patch': v.newer
		})
	}
}

// note_first puts the note before a card's footer, which is cut at the end when it is long.
fn note_first(v StatView, footer string, tr i18n.Translator) string {
	note := older_note(v, tr)
	return if note == '' { footer } else { '${note} · ${footer}' }
}

// note_last adds the note to the text above a card.
fn note_last(v StatView, text string, tr i18n.Translator) string {
	note := older_note(v, tr)
	return if note == '' { text } else { '${text} · ${note}' }
}

fn bracket_label(bracket int, tr i18n.Translator) string {
	return tr.t('stats.bracket.${bracket}', {})
}

// patch_label is 'Patch 16.24', or 'Patches 16.23 + 16.24' when two are added up.
fn patch_label(v StatView, tr i18n.Translator) string {
	return tr.t(if v.patches.len > 1 { 'stats.patches' } else { 'stats.patch' }, {
		'patch': v.patch
	})
}

// build_meta is the header of the champion cards: 'Patch 16.24 · Emerald+'.
fn build_meta(v StatView, tr i18n.Translator) string {
	return '${patch_label(v, tr)} · ${bracket_label(v.bracket, tr)}'
}

// stat_meta is the header: 'Emerald+ · 16.23'.
fn stat_meta(v StatView, tr i18n.Translator) string {
	b := bracket_label(v.bracket, tr)
	return if v.patch == '' { b } else { '${b} · ${v.patch}' }
}

// sample_size writes a count short: 9,500, 41.2K, 2.06 M.
fn sample_size(n int, tr i18n.Translator) string {
	return if n >= 1_000_000 {
		tr.decimal(f64(n) / 1_000_000, 2) + ' M'
	} else if n >= 10_000 {
		tr.decimal(f64(n) / 1000, 1) + 'K'
	} else {
		tr.int(n)
	}
}

// pct writes a percentage that stats computed (52.4 for 52.4%).
fn pct(value f64, places int, tr i18n.Translator) string {
	return tr.percent(value / 100, places)
}

fn stat_sample(v StatView, tr i18n.Translator) string {
	return tr.t('stats.sample', {
		'games':   sample_size(v.matches, tr)
		'bracket': bracket_label(v.bracket, tr)
	})
}

fn role_tabs(tr i18n.Translator) []string {
	return stats.stat_roles.map(tr.t('role.${it}', {}))
}

fn (a &App) tierlist_page(raw string, page int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[StatArgs](raw)!
	p := if page >= 0 && page < stats.stat_roles.len { page } else { 0 }
	role := stats.stat_roles[p]
	v, l := a.role_view(args.bracket, role)!
	look := a.static_look(tr)
	mut rows := []render.TierRow{}
	mut lines := []string{}
	for t, name in stats.tier_names {
		champs := l.ranked.filter(it.tier == t)
		rows << render.TierRow{
			tier:   t
			label:  name
			champs: champs.map(render.TierChamp{
				square: look.square(it.champion)
				rate:   pct(it.win_rate, 1, tr)
				value:  it.win_rate
			})
		}
		if champs.len > 0 {
			lines << '${name}: ' + champs.map('${look.champion_name(it.champion, '')} ${pct(it.win_rate, 1, tr)}').join(', ')
		}
	}
	role_name := tr.t('role.${role}', {})
	mut trace := stat_sample(v, tr) + ' · ' + tr.t('stats.minimum_champion', {
		'n': tr.int(stats.min_champion_games)
	})
	if l.hidden > 0 {
		trace += ' · ' + tr.p('stats.hidden_champions', l.hidden, {})
	}
	trace = note_first(v, trace, tr)
	card := render.TierListCard{
		command: card_command('tierlist', tr)
		tabs:    role_tabs(tr)
		active:  p
		meta:    stat_meta(v, tr)
		rows:    rows
		more:    '+{n}'
		empty:   tr.t('stats.empty', {})
		trace:   trace
	}
	summary := '**${tr.t('tierlist.title', {
		'role': role_name
	})}** · ${stat_meta(v, tr)} · ${trace}'
	return Page{
		image:   card.render(a.card_renderer()!)!
		alt:     if lines.len > 0 { '${summary} · ${lines.join(' · ')}' } else { summary }
		summary: summary
		labels:  role_tabs(tr)
	}
}

fn (a &App) best_page(raw string, _ int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[StatArgs](raw)!
	v, l := a.role_view(args.bracket, args.role)!
	look := a.static_look(tr)
	top := l.ranked#[..5]
	tiles := top.map(render.BestTile{
		square: look.square(it.champion)
		name:   look.champion_name(it.champion, '')
		tier:   it.tier
		label:  stats.tier_names[it.tier]
		rate:   pct(it.win_rate, 1, tr)
		value:  it.win_rate
		pick:   tr.t('stats.pick', {
			'pct': pct(it.pick_rate, 1, tr)
		})
		games:  tr.p('stats.games', it.games, {
			'n': sample_size(it.games, tr)
		})
	})
	title := tr.t('best.title', {
		'role': tr.t('role.${args.role}', {})
	})
	trace := note_first(v, stat_sample(v, tr) + ' · ' + tr.t('stats.minimum_champion', {
		'n': tr.int(stats.min_champion_games)
	}), tr)
	card := render.BestCard{
		command: card_command('best', tr)
		meta:    stat_meta(v, tr)
		title:   title
		tiles:   tiles
		empty:   tr.t('stats.empty', {})
		trace:   trace
	}
	summary := '**${title}** · ${stat_meta(v, tr)} · ${trace}'
	lines := tiles.map('${it.name} ${it.rate} (${it.pick}, ${it.games})')
	return Page{
		image:   card.render(a.card_renderer()!)!
		alt:     if lines.len > 0 { '${summary} · ${lines.join(' · ')}' } else { summary }
		summary: summary
		labels:  [title]
	}
}

fn (a &App) bans_page(raw string, _ int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[StatArgs](raw)!
	v := a.stat_view(args.bracket)!
	look := a.static_look(tr)
	top := stats.most_banned(v.bans, v.matches, 10)
	title := tr.t('bans.title', {})
	trace := stat_sample(v, tr) + ' · ' + tr.t('bans.hint', {})
	card := render.BansCard{
		command: card_command('bans', tr)
		meta:    stat_meta(v, tr)
		title:   title
		tiles:   top.map(render.BanTile{
			square: look.square(it.champion)
			rate:   pct(it.ban_rate, 0, tr)
		})
		empty:   tr.t('stats.empty', {})
		trace:   trace
	}
	summary := '**${title}** · ${stat_meta(v, tr)} · ${stat_sample(v, tr)}'
	lines := top.map('${look.champion_name(it.champion, '')} ${pct(it.ban_rate, 0, tr)}')
	return Page{
		image:   card.render(a.card_renderer()!)!
		alt:     if lines.len > 0 { '${summary} · ${lines.join(', ')}' } else { summary }
		summary: summary
		labels:  [title]
	}
}

// ChampionStats is what the build, counters and synergies pages read for one champion.
struct ChampionStats {
	view     StatView
	role     string
	champion int
	ranked   ?stats.Ranked
	games    int
	wins     int
	hidden   bool // under the minimum: no rates shown
}

// champion_stats reads the champion from the first patch where it has enough games. Without one
// the error tells the preferred patch's count.
fn (a &App) champion_stats(args StatArgs, tr i18n.Translator) !ChampionStats {
	mut failure := ?IError(none)
	for v in a.stat_views(args.bracket)! {
		return a.champion_in(v, args, tr) or {
			if err !is UserError {
				return err
			}
			if failure == none {
				failure = err
			}
			continue
		}
	}
	return failure or { error('stats: no patch to read') }
}

// pairs_of are the champion's matchups or duos in every patch of its view, added up.
fn (a &App) pairs_of(cs ChampionStats, kind int) ![]store.PairStat {
	mut st := a.statistics
	mut rows := [][]store.PairStat{}
	for patch in cs.view.patches {
		rows << st.pairs(patch, cs.view.bracket, kind, cs.role, cs.champion)!
	}
	return stats.add_pairs(rows)
}

fn (a &App) champion_in(v StatView, args StatArgs, tr i18n.Translator) !ChampionStats {
	look := a.static_look(tr)
	name := look.champion_name(args.champion, '')
	role := if args.role != '' {
		args.role
	} else {
		stats.played_role(v.champions, args.champion) or {
			return UserError{
				key:  'stats.no_games'
				args: {
					'champion': name
				}
			}
		}
	}
	mut games := 0
	mut wins := 0
	for c in v.champions {
		if c.champion == args.champion && c.role == role {
			games, wins = c.games, c.wins
		}
	}
	if games < stats.min_champion_games {
		return UserError{
			key:  'stats.too_few'
			args: {
				'champion': name
				'role':     tr.t('role.${role}', {})
				'patch':    patch_label(v, tr)
				'games':    tr.int(games)
				'min':      tr.int(stats.min_champion_games)
			}
		}
	}
	l := stats.role_list(v.champions, v.bans, v.matches, role)
	mut ranked := ?stats.Ranked(none)
	for r in l.ranked {
		if r.champion == args.champion {
			ranked = r
		}
	}
	return ChampionStats{
		view:     v
		role:     role
		champion: args.champion
		ranked:   ranked
		games:    games
		wins:     wins
	}
}

fn build_tabs(cs ChampionStats, command string, look StaticLook, tr i18n.Translator) render.BuildTabs {
	return render.BuildTabs{
		command: card_command(command, tr)
		labels:  if command == 'build' {
			['summary', 'runes', 'matchups'].map(tr.t('build.tab.${it}', {}))
		} else {
			[]string{}
		}
		// Two patches and the ranks do not fit next to the tabs; the footer has the ranks too.
		meta:    if command == 'build' && cs.view.patches.len > 1 {
			patch_label(cs.view, tr)
		} else {
			build_meta(cs.view, tr)
		}
		splash:  look.splash(cs.champion)
		trace:   note_first(cs.view, tr.t('build.trace', {
			'bracket': bracket_label(cs.view.bracket, tr)
			'games':   sample_size(cs.view.matches, tr)
		}), tr)
	}
}

fn (a &App) build_page(raw string, page int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[StatArgs](raw)!
	cs := if page == 2 {
		a.champion_in(a.pairs_view(args.bracket)!, args, tr)!
	} else {
		a.champion_stats(args, tr)!
	}
	look := a.static_look(tr)
	mut st := a.statistics
	choices := st.choices(cs.view.patch, cs.view.bracket, cs.role, cs.champion)!
	labels := ['summary', 'runes', 'matchups'].map(tr.t('build.tab.${it}', {}))
	p := if page >= 0 && page < labels.len { page } else { 0 }
	mut card := render.Image{}
	mut summary := ''
	name := look.champion_name(cs.champion, '')
	match p {
		1 {
			c, s := a.build_runes(cs, choices, look, tr)
			card, summary = c.render(a.card_renderer()!)!, s
		}
		2 {
			c, s := a.matchups_card(cs, 'build', look, tr)!
			card, summary = c.render(a.card_renderer()!)!, s
		}
		else {
			c, s := a.build_summary(cs, choices, look, tr)!
			card, summary = c.render(a.card_renderer()!)!, s
		}
	}
	title := '**${name}** · ${tr.t('role.${cs.role}', {})} · ${build_meta(cs.view, tr)}'
	head := note_last(cs.view, title, tr)
	return Page{
		image:   card
		alt:     '${head} · ${summary}'
		summary: head
		labels:  labels
	}
}

fn (a &App) build_summary(cs ChampionStats, choices []store.ChoiceStat, look StaticLook, tr i18n.Translator) !(render.BuildSummary, string) {
	win_rate := stats.rate(cs.wins, cs.games)
	r := cs.ranked or { stats.Ranked{} }
	mut parts := [tr.t('build.win', {}) + ' ' + pct(win_rate, 1, tr)]
	mut path := []render.BuildItem{}
	mut path_note := ''
	if core := stats.best_choice(choices, 'core', cs.games, stats.Minimums{}, false) {
		ids := core.choice.split(',').map(it.int())
		for i, id in ids {
			path << render.BuildItem{
				icon:  look.item(id)
				order: tr.t('build.order', {
					'n': (i + 1).str()
				})
				name:  look.item_name(id)
			}
		}
		path_note = tr.t('build.path_win', {
			'pct': pct(core.win_rate, 1, tr)
		})
		parts << tr.t('build.path', {}) + ' ' + path.map(it.name).join(' > ') + ' (' + path_note + ')'
	}
	skills := if s := stats.best_choice(choices, 'skills', cs.games, stats.Minimums{}, true) {
		s.choice
	} else {
		''
	}
	priority := if s := stats.best_choice(choices, 'priority', cs.games, stats.Minimums{},
		true)
	{
		s.choice.split('').join(' > ')
	} else if skills != '' {
		stats.skill_priority(skills).split('').join(' > ')
	} else {
		''
	}
	if priority != '' {
		parts << tr.t('build.priority', {}) + ' ' + priority
	}
	pairs := a.pairs_of(cs, store.pair_vs)!
	m := stats.matchups(pairs, stats.Minimums{}, 3)
	return render.BuildSummary{
		tabs:        build_tabs(cs, 'build', look, tr)
		name:        look.champion_name(cs.champion, '')
		sub:         tr.t('build.sub', {
			'role':  tr.t('role.${cs.role}', {})
			'games': tr.p('stats.games', cs.games, {
				'n': sample_size(cs.games, tr)
			})
		})
		tier:        r.tier
		tier_label:  if _ := cs.ranked { stats.tier_names[r.tier] } else { '' }
		stats:       [
			render.BuildStat{tr.t('build.win', {}), pct(win_rate, 1, tr), render.percent_color(win_rate)},
			render.BuildStat{tr.t('build.pick', {}), pct(r.pick_rate, 1, tr), ''},
			render.BuildStat{tr.t('build.ban', {}), pct(r.ban_rate, 1, tr), render.coral},
		]
		path_label:  tr.t('build.path', {})
		path:        path
		path_note:   path_note
		skill_label: tr.t('build.skills', {})
		skills:      skills
		priority:    priority
		prio_label:  tr.t('build.priority', {})
		hard_label:  tr.t('build.hard', {})
		hard:        m.hard.map(look.square(it.choice.int()))
		missing:     tr.t('stats.empty', {})
	}, parts.join(' · ')
}

// RunePage is a 'runes' choice read back: '8000:8008,9111,9103,8017|8300:8321,8347'.
struct RunePage {
	primary   int
	runes     []int // four
	secondary int
	minor     []int // two
}

fn parse_rune_page(text string) ?RunePage {
	halves := text.split('|')
	if halves.len != 2 {
		return none
	}
	a := halves[0].split(':')
	b := halves[1].split(':')
	if a.len != 2 || b.len != 2 {
		return none
	}
	return RunePage{
		primary:   a[0].int()
		runes:     a[1].split(',').map(it.int())
		secondary: b[0].int()
		minor:     b[1].split(',').map(it.int())
	}
}

fn (a &App) build_runes(cs ChampionStats, choices []store.ChoiceStat, look StaticLook, tr i18n.Translator) (render.BuildRunes, string) {
	m := stats.Minimums{}
	tabs := build_tabs(cs, 'build', look, tr)
	name := look.champion_name(cs.champion, '')
	best := stats.best_choice(choices, 'runes', cs.games, m, false) or {
		return render.BuildRunes{
			tabs:    tabs
			name:    name
			missing: tr.t('stats.empty', {})
		}, tr.t('stats.empty', {})
	}
	page := parse_rune_page(best.choice) or { RunePage{} }
	primary := look.rune_tree_view(page.primary, page.runes, true)
	secondary := look.rune_tree_view(page.secondary, page.minor, false)
	mut parts := [
		tr.t('build.page_head', {
			'win':   pct(best.win_rate, 1, tr)
			'share': pct(best.share, 0, tr)
		}),
		'${primary.name}: ' + primary.rows.map(it.name).join(', '),
		'${secondary.name}: ' + secondary.rows.map(it.name).join(', '),
	]
	shards := if s := stats.best_choice(choices, 'shards', cs.games, m, true) {
		s.choice.split(',').map(tr.t('shard.${it}', {}))
	} else {
		[]string{}
	}
	mut spells := []string{}
	mut spells_label := tr.t('build.spells', {})
	if s := stats.best_choice(choices, 'spells', cs.games, m, true) {
		spells = s.choice.split(',').map(look.spell(it.int()))
		spells_label = tr.t('build.spells_share', {
			'pct': pct(s.share, 0, tr)
		})
		parts << '${spells_label}: ' + s.choice.split(',').map(look.spell_name(it.int())).join(', ')
	}
	start := if s := stats.best_choice(choices, 'start', cs.games, m, true) {
		s.choice.split(',').map(look.item(it.int()))
	} else {
		[]string{}
	}
	boots := if s := stats.best_choice(choices, 'boots', cs.games, m, true) {
		parts << tr.t('build.boots', {}) + ': ' + look.item_name(s.choice.int())
		look.item(s.choice.int())
	} else {
		''
	}
	// The alternative: the next best page with another keystone or another secondary tree.
	mut alt := ''
	for p in stats.choice_picks(choices, 'runes', cs.games, m) {
		other := parse_rune_page(p.choice) or { continue }
		if p.share < 5.0 || other.runes.len == 0 || page.runes.len == 0
			|| (other.runes[0] == page.runes[0] && other.secondary == page.secondary) {
			continue
		}
		alt = tr.t('build.alt', {
			'keystone': look.rune_name(other.runes[0])
			'tree':     look.tree_name(other.secondary)
			'win':      pct(p.win_rate, 1, tr)
			'share':    pct(p.share, 0, tr)
		})
		parts << tr.t('build.alt_label', {}) + ': ' + alt
		break
	}
	return render.BuildRunes{
		tabs:         tabs
		name:         name
		headline:     tr.t('build.page_head', {
			'win':   pct(best.win_rate, 1, tr)
			'share': pct(best.share, 0, tr)
		})
		primary:      primary
		secondary:    secondary
		shards_label: tr.t('build.shards', {})
		shards:       shards
		spells_label: spells_label
		spells:       spells
		start_label:  tr.t('build.start', {})
		start:        start
		boots_label:  tr.t('build.boots', {})
		boots:        boots
		alt_label:    tr.t('build.alt_label', {})
		alt:          alt
		missing:      tr.t('stats.empty', {})
	}, parts.join(' · ')
}

// matchups_card is page 3 of /build, /counters (hard and easy lane opponents) and /synergies
// (the duo partners it wins most and least with).
fn (a &App) matchups_card(cs ChampionStats, command string, look StaticLook, tr i18n.Translator) !(render.MatchupsCard, string) {
	vs := a.pairs_of(cs, store.pair_vs)!
	with := a.pairs_of(cs, store.pair_with)!
	m := stats.matchups(vs, stats.Minimums{}, 5)
	d := stats.matchups(with, stats.Minimums{}, 50)
	rows := fn [look, tr] (picks []stats.Pick) []render.MatchRow {
		return picks.map(render.MatchRow{
			square: look.square(it.choice.int())
			name:   look.champion_name(it.choice.int(), '')
			role:   tr.t('role.${it.role}', {})
			rate:   pct(it.win_rate, 1, tr)
			games:  tr.p('stats.games', it.games, {
				'n': sample_size(it.games, tr)
			})
		})
	}
	hard := render.MatchColumn{tr.t('build.hard', {}), render.loss, rows(m.hard)}
	easy := render.MatchColumn{tr.t('build.easy', {}), render.win, rows(m.easy)}
	best_with := render.MatchColumn{tr.t('build.with', {}), render.violet, rows(d.duos#[..5])}
	mut worst := d.duos.clone()
	worst.reverse_in_place()
	worst_with := render.MatchColumn{tr.t('build.worst_with', {}), render.loss, rows(worst.filter(it.win_rate < 50.0)#[..5])}
	columns := match command {
		'counters' { [hard, easy] }
		'synergies' { [best_with, worst_with] }
		else { [hard, easy, best_with] }
	}
	hidden := match command {
		'counters' { m.hidden }
		'synergies' { d.hidden }
		else { m.hidden + d.hidden }
	}
	sub_key := if command == 'synergies' { 'build.sub_duos' } else { 'build.sub_matchups' }
	note := if hidden > 0 {
		tr.p('stats.hidden_pairs', hidden, {
			'min': tr.int(stats.min_pair_games)
		})
	} else {
		tr.t('stats.minimum_pair', {
			'n': tr.int(stats.min_pair_games)
		})
	}
	card := render.MatchupsCard{
		tabs:       build_tabs(cs, command, look, tr)
		active:     if command == 'build' { 2 } else { 0 }
		square:     look.square(cs.champion)
		name:       look.champion_name(cs.champion, '')
		sub:        tr.t(sub_key, {
			'role': tr.t('role.${cs.role}', {})
		})
		head:       tr.t('build.head', {})
		columns:    columns
		empty:      tr.t('stats.empty', {})
		note_label: tr.t('stats.sample_label', {})
		note:       note
	}
	summary := columns.map('${it.label}: ' + it.rows.map('${it.name} ${it.rate} (${it.games})').join(', ')).join(' · ')
	return card, summary
}

fn (a &App) pairs_page(command string, raw string, tr i18n.Translator) !Page {
	args := json2.decode[StatArgs](raw)!
	cs := a.champion_in(a.pairs_view(args.bracket)!, args, tr)!
	look := a.static_look(tr)
	card, lines := a.matchups_card(cs, command, look, tr)!
	name := look.champion_name(cs.champion, '')
	title := '**${tr.t('${command}.title', {
		'champion': name
	})}** · ${tr.t('role.${cs.role}', {})} · ${build_meta(cs.view, tr)}'
	head := note_last(cs.view, title, tr)
	return Page{
		image:   card.render(a.card_renderer()!)!
		alt:     '${head} · ${lines}'
		summary: head
		labels:  [name]
	}
}

fn (l StaticLook) item_name(id int) string {
	d := l.data or { return '#${id}' }
	it := d.items[id] or { return '#${id}' }
	return it.name
}

fn (l StaticLook) spell_name(key int) string {
	d := l.data or { return '#${key}' }
	sp := d.spells[key] or { return '#${key}' }
	return sp.name
}

fn (l StaticLook) rune_name(id int) string {
	d := l.data or { return '#${id}' }
	rn := d.runes[id] or { return '#${id}' }
	return rn.name
}

fn (l StaticLook) tree_name(id int) string {
	d := l.data or { return '#${id}' }
	t := d.tree(id) or { return '#${id}' }
	return t.name
}

fn (l StaticLook) rune_file(icon string) string {
	st := l.store or { return '' }
	if icon == '' || l.patch == '' {
		return ''
	}
	return existing_file(st.rune_icon(l.patch, icon))
}

// rune_tree_view draws a tree with the runes chosen: for the primary tree every row of the
// tree with the chosen rune ringed, for the secondary tree only the two chosen.
fn (l StaticLook) rune_tree_view(tree int, chosen []int, primary bool) render.RuneTreeView {
	d := l.data or { return render.RuneTreeView{} }
	t := d.tree(tree) or { return render.RuneTreeView{} }
	mut rows := []render.RuneRow{}
	if primary {
		for slot in t.slots {
			mut name := ''
			mut runes := []render.RuneChoice{}
			for rn in slot.runes {
				on := rn.id in chosen
				if on {
					name = rn.name
				}
				runes << render.RuneChoice{l.rune_file(rn.icon), on}
			}
			rows << render.RuneRow{runes, name}
		}
	} else {
		for id in chosen {
			rn := d.runes[id] or { continue }
			rows << render.RuneRow{[render.RuneChoice{l.rune_file(rn.icon), true}], rn.name}
		}
	}
	return render.RuneTreeView{
		icon: l.rune_file(t.icon)
		name: t.name
		rows: rows
	}
}
