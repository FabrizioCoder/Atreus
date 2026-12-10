// card_preview renders every card of the kit, in Spanish and English, to PNG files for review:
//   v -prod run tools/card_preview <out dir>
// With STATIC_DIR pointing at a synced Data Dragon store it also draws the rank emblems.
// Pull requests that change how a card looks attach these images. The splash comes from Data
// Dragon, downloaded once into the output directory; the cards themselves never hot-link it.
module main

import net.http
import os
import render
import staticdata
import time

struct Texts {
	locale    string
	link      render.LinkCard
	not_found render.State
	no_data   render.State
	degraded  render.State
	tabs      []string
	meta      string
	trace     string
}

const texts = [
	Texts{
		locale:    'es'
		not_found: render.State{
			command: '/profile'
			kind:    .not_found
			label:   'Sin resultados · LAN'
			title:   'No encontramos a Sombra Arcana#LAN'
			body:    'Revisa el nombre y el tag, o prueba otra región: los Riot ID distinguen el tag pero no las mayúsculas.'
			trace:   'Busca con /profile riot-id:nombre#tag región:LAN'
		}
		no_data:   render.State{
			command: '/profile'
			kind:    .no_data
			label:   'Clasificatoria · Temporada 2026'
			title:   'Aún no hay partidas clasificatorias'
			body:    'Sombra Arcana#LAN no jugó clasificatorias esta temporada. Prueba /history para ver partidas normales.'
			trace:   'Sombra Arcana#LAN · Datos de Riot Games · 21:31'
		}
		degraded:  render.State{
			command: '/profile'
			kind:    .degraded
			label:   'LAN · Servicio degradado'
			title:   'Riot no responde'
			body:    'Las APIs de Riot para LAN están fallando. Reintentamos en 30 s; mientras tanto te mostramos datos guardados.'
			trace:   'Datos de caché · 21:30'
		}
		link:      render.LinkCard{
			riot_id:      'Sombra Arcana#LAN'
			meta:         'Paso 1 de 2 · Expira en 5 min'
			title:        'Verifica tu cuenta'
			steps:        [
				'Abre el cliente y cambia tu icono de invocador por el de la derecha.',
				'Vuelve aquí y pulsa Verificar debajo de esta imagen.',
				'Listo: la cuenta queda vinculada a tu usuario de Discord.',
			]
			now_label:    'Tu icono ahora'
			target_label: 'Pon este'
			icon_word:    'Icono'
			expires:      'Expira en'
			trace:        'Solo comprobamos el icono · nunca pedimos tu contraseña'
			icon_id:      23
			left:         292 * time.second
		}
		tabs:      [
			'Resumen',
			'Clasificatorias',
			'Campeones',
		]
		meta:      'LAN · PARCHE 16.24'
		trace:     'Sombra Arcana#LAN · Datos de Riot Games · 09 dic 21:31'
	},
	Texts{
		locale:    'en'
		not_found: render.State{
			command: '/profile'
			kind:    .not_found
			label:   'No results · LAN'
			title:   'We could not find Sombra Arcana#LAN'
			body:    'Check the name and tag, or try another region: Riot IDs care about the tag but not about capitals.'
			trace:   'Search with /profile riot-id:name#tag region:LAN'
		}
		no_data:   render.State{
			command: '/profile'
			kind:    .no_data
			label:   'Ranked · Season 2026'
			title:   'No ranked games yet'
			body:    'Sombra Arcana#LAN has not played ranked this season. Try /history for normal games.'
			trace:   'Sombra Arcana#LAN · Riot Games data · 21:31'
		}
		degraded:  render.State{
			command: '/profile'
			kind:    .degraded
			label:   'LAN · Degraded service'
			title:   'Riot is not answering'
			body:    'Riot APIs for LAN are failing. We retry in 30 s; meanwhile you see saved data.'
			trace:   'Cached data · 21:30'
		}
		link:      render.LinkCard{
			riot_id:      'Sombra Arcana#LAN'
			meta:         'Step 1 of 2 · Expires in 5 min'
			title:        'Verify your account'
			steps:        [
				'Open the client and change your summoner icon to the one on the right.',
				'Come back and press Verify under this image.',
				'Done: the account is linked to your Discord user.',
			]
			now_label:    'Your icon now'
			target_label: 'Equip this'
			icon_word:    'Icon'
			expires:      'Expires in'
			trace:        'We only check the icon · we never ask for your password'
			icon_id:      23
			left:         292 * time.second
		}
		tabs:      [
			'Summary',
			'Ranked',
			'Champions',
		]
		meta:      'LAN · PATCH 16.24'
		trace:     'Sombra Arcana#LAN · Riot Games data · Dec 09 21:31'
	},
]

fn main() {
	out := if os.args.len > 1 { os.args[1] } else { 'bin/previews' }
	os.mkdir_all(out) or { panic(err) }
	splash := os.join_path(out, 'Ahri_0.jpg')
	if !os.exists(splash) {
		resp := http.get('https://ddragon.leagueoflegends.com/cdn/img/champion/splash/Ahri_0.jpg') or {
			panic(err)
		}
		os.write_file(splash, resp.body) or { panic(err) }
	}
	current_icon := fetch_once(out, 'profileicon-4568.png', ddragon_icon(4568))
	target_icon := fetch_once(out, 'profileicon-23.png', ddragon_icon(23))
	r := render.new_renderer() or { panic(err) }
	long_id := 'WWWWWWWWWWWWWWWW#WWWWW'
	for t in texts {
		for name, st in {
			'state-not-found': t.not_found
			'state-no-data':   t.no_data
			'state-degraded':  t.degraded
		} {
			write(out, '${name}-${t.locale}.png', st.render(r) or { panic(err) })
		}
		frame := render.Frame{
			command: '/profile'
			tabs:    t.tabs
			meta:    t.meta
			trace:   t.trace
			splash:  os.real_path(splash)
		}
		write(out, 'frame-${t.locale}.png', r.png(frame.draw(r).str()) or { panic(err) })
		link := render.LinkCard{
			...t.link
			current_icon: os.real_path(current_icon)
			target_icon:  os.real_path(target_icon)
		}
		write(out, 'link-${t.locale}.png', link.render(r) or { panic(err) })
		profiles(r, out, t, os.real_path(current_icon), os.real_path(splash))
		champion_cards(r, out, t.locale)
		item_cards(r, out, t.locale)
		bravery_card(r, out, t.locale)
		rotation_card(r, out, t.locale)
		status_cards(r, out, t.locale)
		patch_cards(r, out, t.locale)
		lookup_cards(r, out, t.locale)
	}
	// The longest Riot ID, a first-time icon (none yet) and the last seconds.
	link_long := render.LinkCard{
		...texts[0].link
		riot_id:     long_id
		title:       'Verifica tu cuenta de League of Legends ahora mismo, por favor'
		steps:       texts[0].link.steps.map(it.repeat(3))
		target_icon: os.real_path(target_icon)
		icon_id:     28
		left:        9 * time.second
	}
	write(out, 'link-overflow.png', link_long.render(r) or { panic(err) })
	// Longest Riot ID and long text: cut with an ellipsis, never overlapping.
	overflow := render.State{
		command: '/profile'
		kind:    .not_found
		label:   'Sin resultados para ${long_id} en ninguna de las regiones disponibles'
		title:   '${long_id} ${long_id}'
		body:    'palabra '.repeat(80)
		trace:   'Busca con /profile riot-id:nombre#tag '.repeat(5)
	}
	write(out, 'state-overflow.png', overflow.render(r) or { panic(err) })
	emblems(r, out)
}

fn ddragon_icon(id int) string {
	versions := http.get('https://ddragon.leagueoflegends.com/api/versions.json') or { panic(err) }
	patch := versions.body.all_after('"').all_before('"')
	return 'https://ddragon.leagueoflegends.com/cdn/${patch}/img/profileicon/${id}.png'
}

// fetch_once downloads `url` into the output directory the first time.
fn fetch_once(out string, name string, url string) string {
	dst := os.join_path(out, name)
	if !os.exists(dst) {
		resp := http.get(url) or { panic(err) }
		if resp.status_code != 200 {
			panic('${url}: HTTP ${resp.status_code}')
		}
		os.write_file(dst, resp.body) or { panic(err) }
	}
	return dst
}

// emblems draws the stored rank emblems on a card background, as the sync left them (#20).
fn emblems(r &render.Renderer, out string) {
	dir := os.join_path(os.getenv_opt('STATIC_DIR') or { return }, 'emblems')
	if !os.is_dir(dir) {
		return
	}
	mut s := render.new_svg(1200, 560)
	s.rect(0, 0, 1200, 560, fill: render.ink, rx: render.radius)
	for i, tier in staticdata.tiers {
		x := 40 + (i % 5) * 228
		y := 30 + (i / 5) * 265
		s.image(x, y, 200, 200, os.real_path(os.join_path(dir, '${tier}.png')), '')
		s.text(x + 100, y + 232, tier, render.TextStyle{
			family:   render.mono
			size:     render.min_mono
			color:    render.muted
			upper:    true
			anchor:   .middle
			tracking: render.tracking
		})
	}
	write(out, 'emblems.png', r.png(s.str()) or { panic(err) })
}

fn write(dir string, name string, img render.Image) {
	os.write_file(os.join_path(dir, name), img.png.bytestr()) or { panic(err) }
	println('${name}  ${img.width}x${img.height}  ${img.elapsed.milliseconds()} ms')
}
