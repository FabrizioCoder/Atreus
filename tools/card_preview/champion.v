module main

import os
import render
import staticdata

// champion_cards draws /champion and /abilities from the synced Data Dragon details (STATIC_DIR):
// real names, stats and ability text in both languages.
fn champion_cards(r &render.Renderer, out string, locale string) {
	im := images_from_env()
	if im.patch == '' {
		return
	}
	es := locale == 'es'
	mut st := staticdata.new_store(im.dir)
	details := st.details(im.patch, if es { 'es_MX' } else { 'en_US' }) or { return }
	d := details.champions[103] or { return }
	patch := im.patch.all_before_last('.')
	tabs := render.ChampionTabs{
		labels: if es { ['Resumen', 'Aspectos', 'Historia'] } else { ['Summary', 'Skins', 'Lore'] }
		meta:   if es { 'Parche ${patch}' } else { 'Patch ${patch}' }
		trace:  if es { 'Datos de Data Dragon ${patch}' } else { 'Data Dragon ${patch}' }
		splash: im.splash('Ahri')
	}
	summary := render.ChampionSummary{
		tabs:             tabs
		name:             d.name
		title:            d.title
		tags:             d.tags.map(if es {
			{
				'Mage':     'Mago'
				'Assassin': 'Asesino'
			}[it] or { it }
		} else {
			it
		})
		difficulty_label: if es { 'Dificultad' } else { 'Difficulty' }
		difficulty:       d.info.difficulty
		stats:            [
			render.MatchStat{if es { 'Vida' } else { 'Health' }, '${int(d.stats.hp)}', ''},
			render.MatchStat{d.partype, '${int(d.stats.mp)}', ''},
			render.MatchStat{if es { 'Armadura' } else { 'Armor' }, '${int(d.stats.armor)}', ''},
			render.MatchStat{if es { 'Res. mágica' } else { 'Magic res.' }, '${int(d.stats.spellblock)}', ''},
			render.MatchStat{if es { 'Velocidad' } else { 'Speed' }, '${int(d.stats.movespeed)}', ''},
			render.MatchStat{if es { 'Alcance' } else { 'Range' }, '${int(d.stats.attackrange)}', ''},
		]
	}
	write(out, 'champion-1-${locale}.png', summary.render(r) or { panic(err) })
	skin := d.skins.filter(it.num == 1)
	if skin.len > 0 {
		skins := render.ChampionSkins{
			tabs:   tabs
			splash: existing(os.join_path(im.dir, 'splash', 'Ahri_1.jpg'))
			name:   skin[0].name
			count:  if es {
				'Aspecto 1 de ${d.skins.filter(it.num > 0 && !it.is_chroma()).len}'
			} else {
				'Skin 1 of ${d.skins.filter(it.num > 0 && !it.is_chroma()).len}'
			}
		}
		write(out, 'champion-2-${locale}.png', skins.render(r) or { panic(err) })
	}
	lore := render.ChampionLore{
		tabs:  tabs
		name:  d.name
		title: d.title
		blurb: staticdata.plain_text(d.blurb)
	}
	write(out, 'champion-3-${locale}.png', lore.render(r) or { panic(err) })
	keys := ['Q', 'W', 'E', 'R']
	mut rows := [
		render.Ability{
			icon:    existing(st.passive_icon(im.patch, d.passive))
			key:     'P'
			name:    d.passive.name
			desc:    staticdata.plain_text(d.passive.description)
			cost:    if es { 'Pasiva' } else { 'Passive' }
			passive: true
		},
	]
	// The command formats costs the same way (commands/champion.v ability_cost).
	costs := if es {
		['CD 7 s · 55–95 Maná', 'CD 9–5 s · 30 Maná', 'CD 12 s · 60 Maná',
			'CD 140/120/100 s · 100 Maná']
	} else {
		['CD 7 s · 55–95 Mana', 'CD 9–5 s · 30 Mana', 'CD 12 s · 60 Mana',
			'CD 140/120/100 s · 100 Mana']
	}
	for i, sp in d.spells {
		rows << render.Ability{
			icon: existing(st.ability_icon(im.patch, sp))
			key:  keys[i]
			name: sp.name
			desc: staticdata.plain_text(sp.description)
			cost: costs[i]
		}
	}
	abilities := render.AbilitiesCard{
		meta:        if es { 'Ahri · Parche ${patch}' } else { 'Ahri · Patch ${patch}' }
		trace:       if es {
			'Texto completo con /habilidades ahri detalle:Verdadero'
		} else {
			'Full text with /abilities ahri detail:True'
		}
		name:        d.name
		square:      im.square('Ahri')
		order_label: if es { 'Orden recomendado' } else { 'Recommended order' }
		rows:        rows
	}
	write(out, 'abilities-${locale}.png', abilities.render(r) or { panic(err) })
}

// item_cards draws /item (a recipe and a basic item) and /rune from the synced data.
fn item_cards(r &render.Renderer, out string, locale string) {
	im := images_from_env()
	if im.patch == '' {
		return
	}
	es := locale == 'es'
	mut st := staticdata.new_store(im.dir)
	d := st.data(im.patch, if es { 'es_MX' } else { 'en_US' }) or { return }
	patch := im.patch.all_before_last('.')
	for id in [3031, 1038] {
		it := d.items[id] or { continue }
		effect_label, effect := it.effect()
		mut parts := []render.RecipePart{}
		for p in (if it.builds_from.len > 0 { it.builds_from } else { it.builds_into#[..6] }) {
			part := d.items[p.int()] or { continue }
			parts << render.RecipePart{im.item(p.int()), part.name, '${part.gold.total}'}
		}
		card := render.ItemCard{
			meta:         if es { 'Parche ${patch}' } else { 'Patch ${patch}' }
			trace:        if es { 'Datos de Data Dragon ${patch}' } else { 'Data Dragon ${patch}' }
			icon:         im.item(id)
			name:         it.name
			cost:         '${it.gold.total}'
			cost_note:    if es {
				'Oro · se vende por ${it.gold.sell}'
			} else {
				'Gold · sells for ${it.gold.sell}'
			}
			plaintext:    it.plaintext
			stats:        it.stats().map(render.ItemStatLine{'+${it.value}', it.label})
			effect_label: effect_label
			effect:       effect
			recipe_label: if it.builds_from.len > 0 {
				if es { 'Receta' } else { 'Recipe' }
			} else {
				if es { 'Se usa en' } else { 'Builds into' }
			}
			combine:      if it.builds_from.len > 0 { '+${it.gold.base}' } else { '' }
			parts:        parts
		}
		write(out, 'item-${id}-${locale}.png', card.render(r) or { panic(err) })
	}
	tree, row := d.rune_place(8112) or { return }
	rn := d.runes[8112] or { return }
	card := render.RuneCard{
		meta:      '${tree.name} · ${if row == 0 {
			if es { 'Runa clave' } else { 'Keystone' }
		} else {
			''
		}}'
		trace:     if es { 'Datos de Data Dragon ${patch}' } else { 'Data Dragon ${patch}' }
		icon:      existing(st.rune_icon(im.patch, rn.icon))
		name:      rn.name
		tree_icon: existing(st.rune_icon(im.patch, tree.icon))
		tree:      tree.name
		desc:      staticdata.plain_text(rn.short_desc)
	}
	write(out, 'rune-${locale}.png', card.render(r) or { panic(err) })
}

// bravery_card draws a fixed /ultimatebravery roll: Yasuo support, as in the design.
fn bravery_card(r &render.Renderer, out string, locale string) {
	im := images_from_env()
	if im.patch == '' {
		return
	}
	es := locale == 'es'
	mut st := staticdata.new_store(im.dir)
	d := st.data(im.patch, if es { 'es_MX' } else { 'en_US' }) or { return }
	grasp := d.runes[8437] or { return }
	resolve := d.tree(8400) or { return }
	items := [3089, 3157, 3071, 6655, 3020, 3026]
	name := fn [d] (id int) string {
		return (d.items[id] or { staticdata.Item{} }).name
	}
	card := render.BraveryCard{
		trace:          if es {
			'Aleatorio con datos estáticos · pulsa Otra vez para repetir'
		} else {
			'Random from static data · press Again for another'
		}
		splash:         im.splash('Yasuo')
		mode:           if es { 'Modo valiente' } else { 'Brave mode' }
		champion:       'Yasuo'
		label:          if es { 'Tu reto' } else { 'Your challenge' }
		headline:       if es { 'Yasuo Soporte' } else { 'Yasuo Support' }
		sub:            if es {
			'con ${name(3089)} y ${name(3020)}'
		} else {
			'with ${name(3089)} and ${name(3020)}'
		}
		spells_label:   if es { 'Hechizos' } else { 'Spells' }
		spells:         [im.spell('SummonerDot'), im.spell('SummonerExhaust')]
		keystone_label: if es { 'Runa clave' } else { 'Keystone' }
		keystone:       existing(st.rune_icon(im.patch, grasp.icon))
		tree:           existing(st.rune_icon(im.patch, resolve.icon))
		max_label:      if es { 'Maximiza primero' } else { 'Max first' }
		max_key:        'E'
		items_label:    if es { 'Objetos' } else { 'Items' }
		items:          items.map(im.item(it))
		quip:           if es {
			'Si ganas con esto, mereces el rol de leyenda.'
		} else {
			'Win with this and you earn legend status.'
		}
	}
	write(out, 'ultimatebravery-${locale}.png', card.render(r) or { panic(err) })
}

// rotation_card draws /rotation with the fake server's recorded rotation.
fn rotation_card(r &render.Renderer, out string, locale string) {
	im := images_from_env()
	if im.patch == '' {
		return
	}
	es := locale == 'es'
	mut st := staticdata.new_store(im.dir)
	d := st.data(im.patch, if es { 'es_MX' } else { 'en_US' }) or { return }
	free := [103, 61, 517, 145, 122, 234, 222, 412, 897, 64, 111, 81, 134, 112, 238, 84, 119, 89,
		117, 110]
	newbies := [37, 1, 21, 222, 18, 875, 86, 22, 51, 99]
	champ := fn [d, im] (id int) render.RotationChampion {
		c := d.champion(id) or { return render.RotationChampion{} }
		return render.RotationChampion{im.square(c.id), c.name}
	}
	card := render.RotationCard{
		meta:        if es {
			'Semana 50 · hasta el martes 15 dic'
		} else {
			'Week 50 · until Tuesday 15 Dec'
		}
		trace:       if es {
			'Rotación de campeones de Riot · cambia cada martes'
		} else {
			'Champion rotation from Riot · changes every Tuesday'
		}
		title:       if es { 'Rotación gratuita' } else { 'Free rotation' }
		count:       if es { '20 campeones' } else { '20 champions' }
		champions:   free.map(champ(it))
		new_label:   if es {
			'Jugadores nuevos · hasta nivel 10'
		} else {
			'New players · up to level 10'
		}
		new_players: newbies.map(champ(it).square)
	}
	write(out, 'rotation-${locale}.png', card.render(r) or { panic(err) })
}
