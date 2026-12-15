module commands

import i18n
import json2
import render
import staticdata
import veyfert

// /item and /rune (#36): Data Dragon only, in the reply language, with autocomplete.

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'item', description: 'An item: stats, cost and recipe')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('item')]
pub struct ItemCommand {
	app &App
mut:
	item string @[veyfert.Autocomplete; veyfert.Desc: 'The item'; veyfert.MaxLength: 60]
}

@[veyfert.Contexts('guild, bot_dm, private_channel')]
@[veyfert.Declare(name: 'rune', description: 'A rune and what it does')]
@[veyfert.Integrations('guild_install, user_install')]
@[veyfert.Locale('rune')]
pub struct RuneCommand {
	app &App
mut:
	rune string @[veyfert.Autocomplete; veyfert.Desc: 'The rune'; veyfert.MaxLength: 60]
}

struct StaticArgs {
	id int
}

fn (c ItemCommand) autocomplete(mut ctx veyfert.AutocompleteContext) ! {
	ctx.respond(c.app.item_choices(ctx.interaction.locale or { '' }, ctx.value))!
}

fn (c RuneCommand) autocomplete(mut ctx veyfert.AutocompleteContext) ! {
	ctx.respond(c.app.rune_choices(ctx.interaction.locale or { '' }, ctx.value))!
}

// static_data is the data in the reply language, or static.not_ready before the first sync.
fn (a &App) static_data(locale string) !&staticdata.Data {
	icons := a.icons or {
		return UserError{
			key: 'static.not_ready'
		}
	}
	mut st := icons.store
	return st.data('', staticdata.locale_for(locale)) or {
		UserError{
			key: 'static.not_ready'
		}
	}
}

fn (a &App) item_choices(locale string, typed string) []veyfert.Choice {
	d := a.static_data(locale) or { return [] }
	return d.search_items(typed, 25).map(veyfert.Choice{
		name:  (d.items[it] or { staticdata.Item{} }).name
		value: it.str()
	})
}

fn (a &App) rune_choices(locale string, typed string) []veyfert.Choice {
	d := a.static_data(locale) or { return [] }
	return d.search_runes(typed, 25).map(veyfert.Choice{
		name:  it.name
		value: it.id.str()
	})
}

// item_id reads the option: an ID when the user picked a suggestion, otherwise the best match.
fn (a &App) item_id(typed string, tr i18n.Translator) !int {
	d := a.static_data(tr.locale.tag)!
	if typed.int() > 0 && typed.int() in d.items {
		return typed.int()
	}
	found := d.search_items(typed, 1)
	if found.len == 0 {
		return UserError{
			key:  'item.not_found'
			args: {
				'name': typed
			}
		}
	}
	return found[0]
}

fn (a &App) rune_id(typed string, tr i18n.Translator) !int {
	d := a.static_data(tr.locale.tag)!
	if typed.int() > 0 && typed.int() in d.runes {
		return typed.int()
	}
	found := d.search_runes(typed, 1)
	if found.len == 0 {
		return UserError{
			key:  'rune.not_found'
			args: {
				'name': typed
			}
		}
	}
	return found[0].id
}

fn (c ItemCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	caller := info_of(ctx).user_id
	typed := c.item
	app.deferred(mut ctx, 'item', false, fn [app, typed, caller] (tr i18n.Translator) !veyfert.MessageOptions {
		args := json2.encode(StaticArgs{
			id: app.item_id(typed, tr)!
		})
		return app.page_message('item', args, caller, 0, app.item_page(args, 0, false,
			tr)!, tr)!
	})!
}

fn (c RuneCommand) run(mut ctx veyfert.CommandContext) ! {
	app := c.app
	caller := info_of(ctx).user_id
	typed := c.rune
	app.deferred(mut ctx, 'rune', false, fn [app, typed, caller] (tr i18n.Translator) !veyfert.MessageOptions {
		args := json2.encode(StaticArgs{
			id: app.rune_id(typed, tr)!
		})
		return app.page_message('rune', args, caller, 0, app.rune_page(args, 0, false,
			tr)!, tr)!
	})!
}

fn (a &App) item_page(raw string, _ int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[StaticArgs](raw)!
	d := a.static_data(tr.locale.tag)!
	it := d.items[args.id] or {
		return UserError{
			key:  'item.not_found'
			args: {
				'name': '#${args.id}'
			}
		}
	}
	look := a.static_look(tr)
	patch := look.patch_label()
	part := fn [d, look, tr] (id int) render.RecipePart {
		p := d.items[id] or { staticdata.Item{} }
		return render.RecipePart{
			icon: look.item(id)
			name: p.name
			cost: tr.decimal(p.gold.total, 0)
		}
	}
	mut parts := []render.RecipePart{}
	mut used_in := false
	if it.builds_from.len > 0 {
		parts = it.builds_from.map(part(it.int()))
	} else {
		mut seen := map[string]bool{}
		for id in it.builds_into {
			p := d.items[id.int()] or { continue }
			if p.on_rift() && p.name !in seen {
				seen[p.name] = true
				parts << part(id.int())
			}
		}
		used_in = parts.len > 0
	}
	effect_label, effect := it.effect()
	cost := tr.decimal(it.gold.total, 0)
	img := render.ItemCard{
		command:      card_command('item', tr)
		meta:         tr.t('champion.patch', {
			'patch': patch
		})
		trace:        tr.t('champion.trace', {
			'patch': patch
		})
		icon:         look.item(args.id)
		name:         it.name
		cost:         cost
		cost_note:    tr.t('item.cost_note', {
			'sell': tr.decimal(it.gold.sell, 0)
		})
		plaintext:    staticdata.plain_text(it.plaintext)
		stats:        it.stats().map(render.ItemStatLine{
			value: '+${it.value}'
			label: it.label
		})
		effect_label: effect_label
		effect:       effect
		recipe_label: tr.t(if used_in { 'item.used_in' } else { 'item.recipe' }, {})
		combine:      if it.builds_from.len > 0 { '+${tr.decimal(it.gold.base, 0)}' } else { '' }
		parts:        parts
		empty:        tr.t('item.no_recipe', {})
	}.render(a.card_renderer()!)!
	return Page{
		image:   img
		alt:     tr.t('item.alt', {
			'name': it.name
		})
		summary: tr.t('item.summary', {
			'name': it.name
			'cost': cost
		})
		labels:  [tr.t('item.tab', {})]
	}
}

fn (a &App) rune_page(raw string, _ int, _ bool, tr i18n.Translator) !Page {
	args := json2.decode[StaticArgs](raw)!
	d := a.static_data(tr.locale.tag)!
	rn := d.runes[args.id] or {
		return UserError{
			key:  'rune.not_found'
			args: {
				'name': '#${args.id}'
			}
		}
	}
	tree, row := d.rune_place(args.id) or { staticdata.RuneTree{}, 0 }
	look := a.static_look(tr)
	mut icon, mut tree_icon := '', ''
	if st := look.store {
		icon = existing_file(st.rune_icon(look.patch, rn.icon))
		tree_icon = existing_file(st.rune_icon(look.patch, tree.icon))
	}
	place := if row == 0 {
		tr.t('rune.keystone', {})
	} else {
		tr.t('rune.row', {
			'n': row.str()
		})
	}
	img := render.RuneCard{
		command:   card_command('rune', tr)
		meta:      '${tree.name} · ${place}'
		trace:     tr.t('champion.trace', {
			'patch': look.patch_label()
		})
		icon:      icon
		name:      rn.name
		tree_icon: tree_icon
		tree:      tree.name
		desc:      staticdata.plain_text(rn.short_desc)
	}.render(a.card_renderer()!)!
	return Page{
		image:   img
		alt:     tr.t('rune.alt', {
			'name': rn.name
		})
		summary: tr.t('rune.summary', {
			'name': rn.name
			'tree': tree.name
		})
		labels:  [tr.t('rune.tab', {})]
	}
}
