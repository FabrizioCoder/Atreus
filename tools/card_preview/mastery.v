module main

import commands
import i18n
import obs
import os
import render
import riot
import riot.fake
import staticdata
import store
import time

// lookup_cards draws /mastery and /lastplayed (#34) and /live (#33) the way the commands do: Riot answers from
// the fake server's recorded fixtures (a KR account), names and art from STATIC_DIR.
fn lookup_cards(r &render.Renderer, out string, locale string) {
	im := images_from_env()
	if im.patch == '' {
		return
	}
	fixtures := os.join_path(os.dir(os.dir(@DIR)), 'riot', 'fake', 'fixtures')
	mut server := fake.start(fixtures) or { panic(err) }
	defer {
		server.close()
	}
	kv := store.new_memory_kv()
	rc := riot.new_client(riot.HttpTransport{}, riot.new_memory_limiter([
		riot.Limit{100, time.second},
	]), kv, riot.ClientOptions{
		key:      fn () string {
			return 'RGAPI-preview' // gitleaks:allow (fake)
		}
		base_url: server.base_url()
	})
	mut st := staticdata.new_store(im.dir)
	syncer := staticdata.new_syncer(mut st, staticdata.http_fetch, staticdata.SyncOptions{})
	app := &commands.App{
		version:  'preview'
		log:      obs.memory_logger()
		metrics:  obs.new_metrics()
		kv:       kv
		riot:     rc
		renderer: r
		icons:    syncer
	}
	commands.register_pagers(app)
	tr := i18n.new(if locale == 'es' { i18n.latam_spanish } else { i18n.english })
	player := '{"platform":"kr","game_name":"Player 1","tag_line":"FAKE","puuid":"fake-puuid-001-xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}'
	mastery := app.pagers['mastery'] or { return }
	p := mastery(player, 0, false, tr) or { panic(err) }
	write(out, 'mastery-${locale}.png', p.image)
	println('  ${p.summary}')
	last := app.pagers['lastplayed'] or { return }
	for name, champion in {
		'played': 7
		'never':  103
	} {
		lp := last('{"player":${player},"champion":${champion}}', 0, false, tr) or { panic(err) }
		write(out, 'lastplayed-${name}-${locale}.png', lp.image)
		println('  ${lp.summary}')
	}
	// /live (#33): a ranked Solo/Duo game (hand-made fixture) and an ARAM Mayhem one (recorded).
	live := app.pagers['live'] or { return }
	for name, puuid in {
		'ranked': 'fake-puuid-032-'
		'aram':   'fake-puuid-022-'
	} {
		id := puuid + 'x'.repeat(75 - puuid.len)
		args := '{"platform":"kr","game_name":"Sombra Arcana","tag_line":"FAKE","puuid":"${id}"}'
		for page in 0 .. 2 {
			lv := live(args, page, false, tr) or { panic(err) }
			write(out, 'live-${name}-${page + 1}-${locale}.png', lv.image)
			if page == 0 {
				println('  ${lv.summary}')
			}
		}
	}
}
