module commands

import i18n
import json2
import obs
import render
import staticdata
import veyfert

// /champion and /abilities (#35): Data Dragon only, no Riot calls. The champion option
// autocompletes from local data in the user's language.

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'champion', description: 'A champion: stats, skins and lore')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('champion')]
pub struct ChampionCommand {
	app &App
mut:
	champion string @[veyfert.Autocomplete; veyfert.Desc: 'The champion'; veyfert.MaxLength: 40]
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'abilities', description: 'The abilities of a champion')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('abilities')]
pub struct AbilitiesCommand {
	app &App
mut:
	champion string @[veyfert.Autocomplete; veyfert.Desc: 'The champion'; veyfert.MaxLength: 40]
	detail   ?bool  @[veyfert.Desc: 'Also the full text of every ability']
}

struct ChampionArgs {
	number int
	detail bool
}

const max_skins = 23 // a page select holds 25 options: summary, lore and the skins

fn (c ChampionCommand) autocomplete(mut ctx veyfert.AutocompleteContext) ! {
	ctx.respond(c.app.champion_choices(ctx.interaction.locale or { '' }, ctx.value))!
}

fn (c AbilitiesCommand) autocomplete(mut ctx veyfert.AutocompleteContext) ! {
	ctx.respond(c.app.champion_choices(ctx.interaction.locale or { '' }, ctx.value))!
}

// champion_choices suggests champions in the user's language, then in English, from data in
// memory: no network, no database.
fn (a &App) champion_choices(locale string, typed string) []veyfert.Choice {
	icons := a.icons or { return [] }
	mut st := icons.store
	mut seen := map[int]bool{}
	mut out := []veyfert.Choice{}
	for loc in [staticdata.locale_for(locale), 'en_US'] {
		d := st.data('', loc) or { continue }
		for c in d.search(typed, 25) {
			n := c.number()
			if n in seen {
				continue
			}
			seen[n] = true
			out << veyfert.Choice{
				name:  c.name
				value: n.str()
			}
		}
	}
	return out#[..25]
}

// champion_number reads the option: a number when the user picked a suggestion, otherwise the
// best match for what they typed.
fn (a &App) champion_number(typed string, tr i18n.Translator) !int {
	icons := a.icons or {
		return UserError{
			key: 'static.not_ready'
		}
	}
	mut st := icons.store
	for loc in [staticdata.locale_for(tr.locale.tag), 'en_US'] {
		d := st.data('', loc) or {
			return UserError{
				key: 'static.not_ready'
			}
		}
		if typed.int() > 0 && d.champion(typed.int()) != none {
			return typed.int()
		}
		found := d.search(typed, 1)
		if found.len > 0 {
			return found[0].number()
		}
	}
	return UserError{
		key:  'champion.not_found'
		args: {
			'name': typed
		}
	}
}

fn (c ChampionCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	caller := info.user_id
	typed := c.champion
	app.deferred(mut ctx, 'champion', false, fn [app, typed, caller] (tr i18n.Translator) !veyfert.MessageOptions {
		args := json2.encode(ChampionArgs{
			number: app.champion_number(typed, tr)!
		})
		return app.page_message('champion', args, caller, 0, app.champion_page(args, 0,
			false, tr)!, tr)!
	})!
}

fn (c AbilitiesCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	info := info_of(ctx)
	caller := info.user_id
	typed := c.champion
	detail := c.detail or { false }
	app.deferred(mut ctx, 'abilities', false, fn [app, typed, caller, detail] (tr i18n.Translator) !veyfert.MessageOptions {
		args := json2.encode(ChampionArgs{
			number: app.champion_number(typed, tr)!
			detail: detail
		})
		return app.page_message('abilities', args, caller, 0, app.abilities_page(args, 0,
			false, tr)!, tr)!
	})!
}

// ChampionLook is a champion's data in the reply language, with the files of its images.
struct ChampionLook {
	look   StaticLook
	detail staticdata.ChampionDetail
	square string
	splash string
}

fn (a &App) champion_look(number int, tr i18n.Translator) !ChampionLook {
	look := a.static_look(tr)
	mut st := look.store or {
		return UserError{
			key: 'static.not_ready'
		}
	}
	details := st.details(look.patch, staticdata.locale_for(tr.locale.tag)) or {
		return UserError{
			key: 'static.not_ready'
		}
	}
	d := details.champions[number] or {
		return UserError{
			key:  'champion.not_found'
			args: {
				'name': '#${number}'
			}
		}
	}
	return ChampionLook{
		look:   look
		detail: d
		square: look.square(number)
		splash: look.splash(number)
	}
}

fn champion_skins(d staticdata.ChampionDetail) []staticdata.Skin {
	return d.skins.filter(it.num > 0 && !it.is_chroma())#[..max_skins]
}

// champion_labels: the summary, one page per skin (the page select doubles as the skin
// select), then the lore.
fn champion_labels(d staticdata.ChampionDetail, tr i18n.Translator) []string {
	mut labels := [tr.t('champion.tab.summary', {})]
	for s in champion_skins(d) {
		labels << tr.t('champion.skin_page', {
			'name': s.name
		})
	}
	labels << tr.t('champion.tab.lore', {})
	return labels
}

fn (a &App) champion_page(raw string, page int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[ChampionArgs](raw)!
	cl := a.champion_look(args.number, tr)!
	d := cl.detail
	labels := champion_labels(d, tr)
	at := if page < 0 || page >= labels.len { 0 } else { page }
	patch := cl.look.patch_label()
	tabs := render.ChampionTabs{
		command: card_command('champion', tr)
		labels:  [tr.t('champion.tab.summary', {}), tr.t('champion.tab.skins', {}),
			tr.t('champion.tab.lore', {})]
		meta:    tr.t('champion.patch', {
			'patch': patch
		})
		trace:   tr.t('champion.trace', {
			'patch': patch
		})
		splash:  cl.splash
	}
	skins := champion_skins(d)
	mut summary := tr.t('champion.summary', {
		'name':  d.name
		'title': d.title
	})
	r := a.card_renderer()!
	img := if at == 0 {
		render.ChampionSummary{
			tabs:             tabs
			name:             d.name
			title:            d.title
			tags:             d.tags.map(tr.t('champion.class.${it}', {}))
			difficulty_label: tr.t('champion.difficulty', {})
			difficulty:       d.info.difficulty
			stats:            champion_stats(d, tr)
		}.render(r)!
	} else if at == labels.len - 1 {
		summary = tr.t('champion.lore_link', {
			'name': d.name
			'url':  lore_url(d.id, tr)
		})
		render.ChampionLore{
			tabs:  tabs
			name:  d.name
			title: d.title
			blurb: staticdata.plain_text(d.blurb)
		}.render(r)!
	} else {
		skin := skins[at - 1]
		mut file := ''
		if a.icons != none {
			mut icons := a.icons or { panic('unreachable') }
			file = icons.skin_splash(d.id, skin.num) or {
				a.log.warn('skin splash unavailable', obs.err_fields(err))
				''
			}
		}
		render.ChampionSkins{
			tabs:   tabs
			splash: file
			name:   skin.name
			count:  tr.t('champion.skin_count', {
				'n':     at.str()
				'total': skins.len.str()
			})
		}.render(r)!
	}
	return Page{
		image:   img
		alt:     tr.t('champion.alt', {
			'name': d.name
			'page': labels[at]
		})
		summary: summary
		labels:  labels
	}
}

fn champion_stats(d staticdata.ChampionDetail, tr i18n.Translator) []render.MatchStat {
	s := d.stats
	return [
		render.MatchStat{tr.t('champion.stat.hp', {}), tr.decimal(s.hp, 0), ''},
		render.MatchStat{if s.mp > 0 && d.partype != '' {
			d.partype
		} else {
			tr.t('champion.stat.resource', {})
		}, if s.mp > 0 { tr.decimal(s.mp, 0) } else { '—' }, ''},
		render.MatchStat{tr.t('champion.stat.armor', {}), tr.decimal(s.armor, 0), ''},
		render.MatchStat{tr.t('champion.stat.mr', {}), tr.decimal(s.spellblock, 0), ''},
		render.MatchStat{tr.t('champion.stat.speed', {}), tr.decimal(s.movespeed, 0), ''},
		render.MatchStat{tr.t('champion.stat.range', {}), tr.decimal(s.attackrange, 0), ''},
	]
}

// lore_url is the champion's page on Universe, in the reply language.
fn lore_url(id string, tr i18n.Translator) string {
	return 'https://universe.leagueoflegends.com/${staticdata.locale_for(tr.locale.tag)}/champion/${id.to_lower()}/'
}

fn (a &App) abilities_page(raw string, _ int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[ChampionArgs](raw)!
	cl := a.champion_look(args.number, tr)!
	d := cl.detail
	st := cl.look.store or {
		return UserError{
			key: 'static.not_ready'
		}
	}
	patch := cl.look.patch
	keys := ['Q', 'W', 'E', 'R']
	mut rows := [
		render.Ability{
			icon:    existing_file(st.passive_icon(patch, d.passive))
			key:     'P'
			name:    d.passive.name
			desc:    staticdata.plain_text(d.passive.description)
			cost:    tr.t('abilities.passive', {})
			passive: true
		},
	]
	for i, sp in d.spells {
		if i >= keys.len {
			break
		}
		rows << render.Ability{
			icon: existing_file(st.ability_icon(patch, sp))
			key:  keys[i]
			name: sp.name
			desc: staticdata.plain_text(sp.description)
			cost: ability_cost(sp, d.partype, tr)
		}
	}
	mut summary := tr.t('abilities.summary', {
		'name': d.name
	})
	if args.detail {
		summary += '\n' + rows.map('**${it.key} · ${it.name}**: ${it.desc}').join('\n')
	}
	img := render.AbilitiesCard{
		command:     card_command('abilities', tr)
		meta:        tr.t('abilities.meta', {
			'name':  d.name
			'patch': cl.look.patch_label()
		})
		trace:       if args.detail {
			tr.t('champion.trace', {
				'patch': cl.look.patch_label()
			})
		} else {
			tr.t('abilities.trace', {
				'name': d.name.to_lower()
			})
		}
		name:        d.name
		square:      cl.square
		order_label: tr.t('abilities.order', {})
		rows:        rows
	}.render(a.card_renderer()!)!
	return Page{
		image:   img
		alt:     tr.t('abilities.alt', {
			'name': d.name
		})
		summary: summary#[..3900]
		labels:  [tr.t('abilities.tab', {})]
	}
}

// ability_cost is 'CD 9–5 s · 30 Maná': a range for basic abilities, every rank for the
// ultimate, and no cost when the ability is free.
fn ability_cost(sp staticdata.AbilityData, partype string, tr i18n.Translator) string {
	mut parts := [tr.t('abilities.cooldown', {
		'cd': burn(sp.cooldown_burn)
	})]
	if sp.resource.contains('{{ cost }}') && sp.cost_burn != '0' && sp.cost_burn != '' {
		word := if sp.resource.contains('abilityresourcename') {
			partype
		} else {
			resource_word(sp.resource)
		}
		parts << '${burn(sp.cost_burn)} ${word}'.trim_space()
	}
	return parts.join(' · ')
}

// burn shortens Data Dragon's per-rank values: '7/7/7/7/7' → '7', '55/65/75/85/95' → '55–95',
// '140/120/100' stays.
fn burn(b string) string {
	parts := b.split('/')
	if parts.all(it == parts[0]) {
		return parts[0]
	}
	return if parts.len >= 4 { '${parts[0]}–${parts.last()}' } else { b }
}

// resource_word is what an ability costs when it is not the champion's resource:
// '{{ cost }} de vida' → 'vida'.
fn resource_word(resource string) string {
	mut out := resource.replace('{{ cost }}', '')
	for out.contains('{{') && out.contains('}}') {
		out = out.all_before('{{') + out.all_after('}}')
	}
	out = out.trim_space()
	return if out.starts_with('de ') { out[3..] } else { out }
}
