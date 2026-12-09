module commands

import i18n
import json2
import obs
import os
import render
import staticdata
import store
import time
import veyfert
import veyfert.testing

// Commands built on Data Dragon (#35): a store synced from staticdata/testdata through a fake
// CDN, so nothing goes to the network.

const st_testdata = os.join_path(os.dir(os.dir(@FILE)), 'staticdata', 'testdata')

struct StaticSetup {
mut:
	app &App
	bot &veyfert.Client
	api &testing.Transport
	dir string
}

fn st_setup() StaticSetup {
	r := render.new_renderer() or { panic(err) }
	png := r.png('<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"><rect width="4" height="4" fill="#7C5CFF"/></svg>') or {
		panic(err)
	}.png
	dir := os.join_path(os.vtmp_dir(), 'atreus-static-cmd-${os.getpid()}-${time.now().unix_nano()}')
	mut st := staticdata.new_store(dir)
	mut sy := staticdata.new_syncer(mut st, fn [png] (url string) ![]u8 {
		if url.ends_with('/api/versions.json') {
			return '["16.24.1"]'.bytes()
		}
		if url.contains('/docs/lol/queues.json') {
			return os.read_bytes(os.join_path(st_testdata, 'queues.json'))
		}
		if url.contains('/data/') {
			locale := url.all_after('/data/').all_before('/')
			return os.read_bytes(os.join_path(st_testdata, locale, url.all_after_last('/')))
		}
		return png
	}, staticdata.SyncOptions{})
	res := sy.sync() or { panic(err) }
	assert res.failed.len == 0, res.failed.str()
	app := &App{
		version:  'test'
		website:  ''
		log:      obs.memory_logger()
		metrics:  obs.new_metrics()
		kv:       store.new_memory_kv()
		renderer: r
		icons:    sy
	}
	mut api := testing.new_transport()
	mut bot := testing.client(none, api)
	install_defaults(mut bot, app)
	add_all(mut bot, app)
	return StaticSetup{
		app: app
		bot: bot
		api: api
		dir: dir
	}
}

fn (s StaticSetup) close() {
	os.rmdir_all(s.dir) or {}
}

// Autocomplete answers from memory in the user's language, and in English as a fallback.
fn test_champion_autocomplete() {
	s := st_setup()
	defer {
		s.close()
	}
	wu := s.app.champion_choices('es-ES', 'wu')
	assert wu.map(it.name) == ['Wukong'], wu.str()
	assert s.app.champion_choices('en-US', 'ah').map(it.name) == ['Ahri']
	assert s.app.champion_choices('es-ES', 'monkey').map(it.name) == ['Wukong'], 'English id names'
	assert s.app.champion_choices('es-ES', '').len == 3
	sw := time.new_stopwatch()
	for _ in 0 .. 100 {
		s.app.champion_choices('es-419', 'j')
	}
	assert sw.elapsed() < 100 * time.millisecond, 'under 1 ms a call: ${sw.elapsed()}'
}

fn test_champion_number() ! {
	s := st_setup()
	defer {
		s.close()
	}
	es := i18n.new(i18n.spanish)
	assert s.app.champion_number('103', es)! == 103
	assert s.app.champion_number('jinx', es)! == 222
	s.app.champion_number('Nobody', es) or {
		assert s.app.error_text(es, err, '').contains('Nobody')
		return
	}
	assert false, 'an unknown champion is an error'
}

// Summary, one page per skin (chromas left out) and the lore; every page renders.
fn test_champion_pages() ! {
	s := st_setup()
	defer {
		s.close()
	}
	es := i18n.new(i18n.spanish)
	args := json2.encode(ChampionArgs{
		number: 103
	})
	first := s.app.champion_page(args, 0, false, es)!
	assert first.labels.len == 4, first.labels.str()
	assert first.labels[0] == 'Resumen' && first.labels[3] == 'Historia'
	assert first.labels[1].starts_with('Aspecto · ')
	assert first.summary.contains('Ahri') && first.summary.contains('Nueve Colas')
	for page in 0 .. first.labels.len {
		p := s.app.champion_page(args, page, false, es)!
		assert p.image.width == 1200 && p.image.height == 675
		assert p.alt.contains(p.labels[page])
	}
	lore := s.app.champion_page(args, 3, false, es)!
	assert lore.summary.contains('https://universe.leagueoflegends.com/es_MX/champion/ahri/')
}

fn test_abilities_page() ! {
	s := st_setup()
	defer {
		s.close()
	}
	en := i18n.new(i18n.english)
	p := s.app.abilities_page(json2.encode(ChampionArgs{ number: 103, detail: true }),
		0, false, en)!
	assert p.image.width == 1200 && p.image.height == 800
	assert p.summary.contains('**Q · Orb of Deception**'), p.summary
	assert p.summary.contains('**P · '), 'the passive first'
	brief := s.app.abilities_page(json2.encode(ChampionArgs{ number: 103 }), 0, false, en)!
	assert !brief.summary.contains('Orb of Deception')
}

fn test_ability_costs() {
	en := i18n.new(i18n.english)
	assert burn('7') == '7' && burn('7/7/7/7/7') == '7'
	assert burn('55/65/75/85/95') == '55–95' && burn('140/120/100') == '140/120/100'
	assert resource_word('{{ cost }} de vida') == 'vida'
	assert resource_word('{{ cost }} {{ abilityresourcename }} per second') == 'per second'
	q := staticdata.AbilityData{
		cooldown_burn: '9/8/7/6/5'
		cost_burn:     '30'
		resource:      '{{ cost }} {{ abilityresourcename }}'
	}
	assert ability_cost(q, 'Mana', en) == 'CD 9–5 s · 30 Mana'
	free := staticdata.AbilityData{
		cooldown_burn: '12'
		cost_burn:     '0'
		resource:      'No Cost'
	}
	assert ability_cost(free, 'Mana', en) == 'CD 12 s'
}

// The command end to end: deferred, then the card with page controls.
fn test_champion_command() {
	mut s := st_setup()
	defer {
		s.close()
	}
	before := s.api.requests().len
	first := s.bot.handle_http(testing.command_interaction('champion',
		'[{"name":"champion","type":3,"value":"jinx"}]',
		user_id: '7'
	), 2 * time.second).body
	assert first.contains('"type":5'), first
	edit := s.api.wait(before + 1, 20 * time.second) or { panic('no edit') }.body
	assert edit.contains('attachment://card.png') && edit.contains('pg:champion:'), edit
	assert edit.contains('Jinx'), edit
}

// /item: stats, gold and a recipe that adds up; a basic item shows what it builds into.
fn test_item_page() ! {
	s := st_setup()
	defer {
		s.close()
	}
	es := i18n.new(i18n.spanish)
	assert s.app.item_choices('es-ES', 'filo').map(it.name) == ['Filo del Infinito']
	assert s.app.item_id('3031', es)! == 3031 && s.app.item_id('espad', es)! == 1038
	p := s.app.item_page(json2.encode(StaticArgs{ id: 3031 }), 0, false, es)!
	assert p.image.width == 1200 && p.image.height == 675
	assert p.summary.contains('Filo del Infinito') && p.labels == ['Objeto']
	basic := s.app.item_page(json2.encode(StaticArgs{ id: 1038 }), 0, false, es)!
	assert basic.summary.contains('Espad')
	s.app.item_id('Nada de nada', es) or {
		assert s.app.error_text(es, err, '').contains('Nada de nada')
		return
	}
	assert false, 'an unknown item is an error'
}

fn test_rune_page() ! {
	s := st_setup()
	defer {
		s.close()
	}
	en := i18n.new(i18n.english)
	assert s.app.rune_choices('en-US', 'electro').map(it.name) == ['Electrocute']
	p := s.app.rune_page(json2.encode(StaticArgs{ id: s.app.rune_id('electrocute', en)! }),
		0, false, en)!
	assert p.image.width == 1200 && p.image.height == 480
	assert p.summary == '**Electrocute** · Domination', p.summary
}
