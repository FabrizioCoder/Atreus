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
