module commands

import i18n
import json2
import obs
import os
import render
import riot
import staticdata
import stats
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
		if url.ends_with('/cherry-augments.json') {
			locale := if url.contains('/es_mx/') { 'es_MX' } else { 'en_US' }
			return os.read_bytes(os.join_path(st_testdata, locale, 'cherry-augments.json'))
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

// Every roll is legal: one pair of boots, no item twice, Smite exactly in the jungle, a
// keystone of the rolled tree. The same seed rolls the same.
fn test_bravery_rolls_are_legal() ! {
	s := st_setup()
	defer {
		s.close()
	}
	data := s.app.static_data('en-US')!
	legendary, boots := legal_items(data)
	assert boots.len == 3, 'tier 2 boots only: ${boots}'
	assert 3168 !in boots, 'a tier 3 upgrade is not bought directly'
	assert 1038 !in legendary && 3031 in legendary, 'components are not legendaries'
	assert roll(data, 42) == roll(data, 42)
	mut roles := map[string]bool{}
	for seed in u64(1) .. 300 {
		r := roll(data, seed)
		roles[r.role] = true
		assert r.champion in data.champions
		mut seen := map[int]bool{}
		for it in r.items {
			assert it !in seen, 'seed ${seed}: ${r.items}'
			seen[it] = true
		}
		assert r.items.filter(it in boots).len == 1
		assert r.items.len == 6 || r.items.len == legendary.len + 1
		assert r.spells.len == 2 && r.spells[0] != r.spells[1]
		assert (smite in r.spells) == (r.role == 'JUNGLE'), 'seed ${seed}: ${r}'
		tree := data.tree(r.tree) or { return error('no tree ${r.tree}') }
		assert tree.slots[0].runes.any(it.id == r.keystone)
		assert r.max_key in ['Q', 'W', 'E']
	}
	assert roles.len == 5
}

fn test_bravery_page() ! {
	s := st_setup()
	defer {
		s.close()
	}
	es := i18n.new(i18n.spanish)
	args := json2.encode(BraveryArgs{
		seed: 7
	})
	p := s.app.bravery_page(args, 0, false, es)!
	assert p.image.width == 1200 && p.image.height == 675
	assert p.refresh == 'Otra vez' && p.labels.len == 1
	assert s.app.bravery_page(args, 0, false, es)!.summary == p.summary, 'the stored seed'
	mut other := false
	for _ in 0 .. 5 {
		if s.app.bravery_page(args, 0, true, es)!.summary != p.summary {
			other = true
		}
	}
	assert other, 'Otra vez rolls again'
	msg := s.app.page_message('ultimatebravery', args, '7', 0, p, es)!
	assert json2.encode(msg.components).contains('Otra vez')
}

// The statistics commands (#56, #57) over 1,200 aggregated sample games: Jinx bottom (60%
// wins) against champion 51 with champion 412 as support, Ahri mid and banned in a quarter of
// the games, Wukong top in 500 games only.
fn sample_stats() &store.MemoryStats {
	mut st := store.new_memory_stats()
	for i in 0 .. 1200 {
		win := i % 5 < 3
		mut players := [
			store.StatPlayer{
				team:     100
				role:     'BOTTOM'
				champion: 222
				win:      win
				opponent: 51
				runes:    if i % 3 == 0 {
					'8100:8112,8126,8137,8135|8000:9111,9105'
				} else {
					'8000:8008,9111,9105,8014|8100:8126,8137'
				}
				shards:   '5005,5008,5011'
				spells:   '4,7'
				core:     if i % 3 == 0 { '3031,3089,3157' } else { '3031,3157,6655' }
				boots:    '3006'
				start:    '1001,2003'
				skills:   'QWEQQRQEQEREEWW'
				priority: 'QEW'
			},
			store.StatPlayer{
				team:     100
				role:     'UTILITY'
				champion: 412
				win:      win
			},
			store.StatPlayer{
				team:     200
				role:     'BOTTOM'
				champion: 51
				win:      !win
				opponent: 222
			},
			store.StatPlayer{
				team:     200
				role:     'MIDDLE'
				champion: 103
				win:      !win
			},
		]
		if i < 500 {
			players << store.StatPlayer{
				team:     100
				role:     'TOP'
				champion: 62
				win:      win
			}
		}
		st.save(store.StatMatch{
			match_id: 'KR_${i}'
			platform: 'kr'
			patch:    '16.24'
			tier:     if i % 2 == 0 { 5 } else { 2 }
			bans:     if i % 4 == 0 { [103] } else { []int{} }
		}, players) or { panic(err) }
	}
	st.aggregate('16.24') or { panic(err) }
	return st
}

fn stat_args(role string, champion int) string {
	return json2.encode(StatArgs{
		role:     role
		champion: champion
	})
}

fn test_stat_pages() ! {
	mut s := st_setup()
	defer { s.close() }
	en := i18n.new(i18n.english)
	// Nothing aggregated yet: the cards say so.
	empty := s.app.tierlist_page(stat_args('', 0), 0, false, en)!
	assert empty.summary.starts_with('**Top tier list** · All ranks · '), empty.summary
	assert empty.labels == ['Top', 'Jungle', 'Mid', 'Bot', 'Support']
	if _ := s.app.build_page(stat_args('', 222), 0, false, en) {
		assert false, 'no games of Jinx yet'
	} else {
		assert err is UserError && (err as UserError).key == 'stats.no_games'
	}
	mut app := unsafe { s.app }
	app.statistics = sample_stats()
	bot := s.app.tierlist_page(stat_args('', 0), 3, false, en)!
	assert bot.summary.contains('Bot tier list') && bot.summary.contains('Sample: 1,200 games')
	assert bot.alt.contains('S+: Jinx 60.0%') && bot.alt.contains('#51 40.0%'), bot.alt
	assert bot.image.height == render.height_tierlist
	top := s.app.tierlist_page(stat_args('', 0), 0, false, en)!
	assert top.summary.contains('1 champion under the minimum is not shown'), top.summary
	best := s.app.best_page(stat_args('BOTTOM', 0), 0, false, en)!
	assert best.alt.contains('Jinx 60.0% (Pick 100.0%, 1,200 games)'), best.alt
	bans := s.app.bans_page(stat_args('', 0), 0, false, en)!
	assert bans.alt.contains('Ahri 25%'), bans.alt
	// /build: the role is Jinx's main one; the path, page and skills win or are the most played.
	summary := s.app.build_page(stat_args('', 222), 0, false, en)!
	assert summary.labels == ['Summary', 'Runes', 'Matchups']
	assert summary.summary.starts_with('**Jinx** · Bot · Patch 16.24 · All ranks'), summary.summary
	assert summary.alt.contains('Win 60.0%')
	assert summary.alt.contains('Priority Q > E > W'), summary.alt
	assert summary.alt.contains('Core path Infinity Edge'), summary.alt
	assert summary.image.height == render.height_build
	runes := s.app.build_page(stat_args('', 222), 1, false, en)!
	assert runes.alt.contains('Most winning page · 60.0% · used in 67%'), runes.alt
	assert runes.alt.contains('Precision: ') && runes.alt.contains('Alternative: '), runes.alt
	matchups := s.app.build_page(stat_args('', 222), 2, false, en)!
	assert matchups.alt.contains('Easy against: #51 60.0% (1,200 games)'), matchups.alt
	assert matchups.alt.contains('Best with: #412 60.0%'), matchups.alt
	counters := s.app.pairs_page('counters', stat_args('BOTTOM', 222), en)!
	assert counters.summary.starts_with('**Jinx counters** · Bot'), counters.summary
	assert counters.alt.contains('Hard against: ·') || counters.alt.contains('Hard against: ')
	synergies := s.app.pairs_page('synergies', stat_args('', 222), en)!
	assert synergies.alt.contains('Best with: #412 60.0%'), synergies.alt
	// Under the minimum sample: no numbers.
	if _ := s.app.build_page(stat_args('', 62), 0, false, en) {
		assert false, 'Wukong has 500 games'
	} else {
		assert err is UserError && (err as UserError).key == 'stats.too_few'
	}
	es := i18n.new(i18n.spanish)
	es_page := s.app.build_page(stat_args('', 222), 0, false, es)!
	assert es_page.summary.contains('Parche 16.24 · Todos los rangos'), es_page.summary
}

// two_patches has a full 16.23 (Jinx against 51, Ahri mid) and a 16.24 that just got enough
// matches: Jinx has 1,100 games there but no opponent has 400, and Ahri has 500 games.
fn two_patches() &store.MemoryStats {
	mut st := store.new_memory_stats()
	for patch in ['16.23', '16.24'] {
		fresh := patch == '16.24'
		for i in 0 .. stats.min_patch_matches {
			mut players := []store.StatPlayer{}
			if !fresh || i < 1100 {
				opponent := if fresh { 51 + i % 3 } else { 51 }
				players << store.StatPlayer{
					team:     100
					role:     'BOTTOM'
					champion: 222
					win:      i % 5 < 3
					opponent: opponent
				}
				players << store.StatPlayer{
					team:     200
					role:     'BOTTOM'
					champion: opponent
					win:      i % 5 >= 3
					opponent: 222
				}
			}
			if !fresh || i < 500 {
				players << store.StatPlayer{
					team:     100
					role:     'MIDDLE'
					champion: 103
					win:      i % 2 == 0
				}
			}
			st.save(store.StatMatch{
				match_id: '${patch}_${i}'
				platform: 'kr'
				patch:    patch
			}, players) or { panic(err) }
		}
		st.aggregate(patch) or { panic(err) }
	}
	return st
}

// A new patch does not empty the cards: the older one answers, and the card says why.
fn test_the_older_patch_answers_until_the_new_one_has_games() ! {
	mut s := st_setup()
	defer { s.close() }
	en := i18n.new(i18n.english)
	es := i18n.new(i18n.spanish)
	mut app := unsafe { s.app }
	app.statistics = two_patches()
	note := '16.24 has too few games yet'
	// Jinx has enough games in the new patch. Her matchups do not: both patches are added up.
	build := s.app.build_page(stat_args('', 222), 0, false, en)!
	assert build.summary.contains('Patch 16.24') && !build.summary.contains(note), build.summary
	counters := s.app.pairs_page('counters', stat_args('', 222), en)!
	assert counters.summary.contains('· Patches 16.23 + 16.24 ·') && !counters.summary.contains(note), counters.summary
	assert counters.alt.contains('Easy against: #51 60.0% (5,367 games)'), counters.alt
	matchups := s.app.build_page(stat_args('', 222), 2, false, en)!
	assert matchups.summary.contains('· Patches 16.23 + 16.24 ·'), matchups.summary
	assert s.app.pairs_page('synergies', stat_args('', 222), es)!.summary.contains('· Parches 16.23 + 16.24 ·')
	// Ahri does not have enough games in the new patch.
	ahri := s.app.build_page(stat_args('', 103), 0, false, es)!
	assert ahri.summary.contains('Parche 16.23'), ahri.summary
	assert ahri.summary.contains('16.24 aún tiene pocas partidas'), ahri.summary
	// A role's list comes from the patch that ranks more champions.
	list := s.app.tierlist_page(stat_args('', 0), 3, false, en)!
	assert list.summary.contains('· 16.23 ·') && list.summary.contains(note), list.summary
	assert list.alt.contains('#51 40.0%'), list.alt
	best := s.app.best_page(stat_args('BOTTOM', 0), 0, false, en)!
	assert best.summary.contains(note), best.summary
	// Bans need no minimum per champion: they are always the new patch's.
	assert s.app.bans_page(stat_args('', 0), 0, false, en)!.summary.contains('16.24')
	// In no patch: the answer is still the minimum.
	if _ := s.app.pairs_page('counters', stat_args('', 62), en) {
		assert false, 'Wukong was never played'
	} else {
		assert err is UserError && (err as UserError).key == 'stats.no_games'
	}
}

fn test_stat_commands_answer() {
	mut s := st_setup()
	defer { s.close() }
	mut app := unsafe { s.app }
	app.statistics = sample_stats()
	for name, opts in {
		'tierlist':  '[{"name":"role","type":3,"value":"adc"}]'
		'best':      '[{"name":"role","type":3,"value":"adc"}]'
		'bans':      '[]'
		'build':     '[{"name":"champion","type":3,"value":"Jinx"}]'
		'counters':  '[{"name":"champion","type":3,"value":"222"}]'
		'synergies': '[{"name":"champion","type":3,"value":"jinx"},{"name":"bracket","type":3,"value":"all"}]'
	} {
		before := s.api.requests().len
		first := s.bot.handle_http(testing.command_interaction(name, opts, user_id: '7'),
			2 * time.second).body
		assert first.contains('"type":5'), '${name}: ${first}'
		edit := s.api.wait(before + 1, 20 * time.second) or { panic('${name}: no edit') }.body
		assert edit.contains('attachment://card.png') && edit.contains('pg:${name}:'), '${name}: ${edit}'
	}
}

// The augments of an Arena card come from the synced list, in the user's language.
fn test_arena_look() {
	s := st_setup()
	defer {
		s.close()
	}
	es := s.app.arena_look(i18n.new(i18n.spanish))
	a := es.augment(1344)
	assert a.name == 'Forma Final' && a.grade == .prismatic && os.exists(a.icon)
	assert s.app.arena_look(i18n.new(i18n.english)).augment(1344).name == 'Final Form'
	assert es.augment(999999) == render.AugmentTile{}, 'newer than the list'
	assert s.app.static_look(i18n.new(i18n.spanish)).augment(1344).name == '', 'only Arena reads them'
	// Without the list the cards still work.
	os.rmdir_all(os.join_path(s.dir, 'augments')) or { panic(err) }
	assert s.app.arena_look(i18n.new(i18n.spanish)).champion_name(103, '') == 'Ahri'
}

// Cards name their command as the reader's Discord shows it.
fn test_cards_name_the_command_in_their_language() {
	en := i18n.new(i18n.english)
	es := i18n.new(i18n.latam_spanish)
	for name, shown in {
		'profile':    '/perfil'
		'match':      '/partida'
		'status':     '/estado'
		'lastplayed': '/últimavez'
		'build':      '/build'
	} {
		assert card_command(name, en) == '/${name}'
		assert card_command(name, es) == shown
	}
	assert build_tabs(ChampionStats{}, 'synergies', StaticLook{}, es).command == '/sinergias'
	app := &App{
		log:     obs.memory_logger()
		metrics: obs.new_metrics()
	}
	assert app.status_card(.kr, riot.PlatformStatus{}, time.now(), es).command == '/estado'
}
