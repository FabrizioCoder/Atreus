module staticdata

import os
import sync
import time

const testdata = os.join_path(os.dir(@FILE), 'testdata')

// Cdn stands in for Data Dragon and CommunityDragon: data from testdata/, a few bytes for any
// image, and a list of the versions it publishes that a test can change.
@[heap]
struct Cdn {
mut:
	mu       &sync.Mutex = sync.new_mutex()
	versions []string    = ['16.24.1', '16.23.1']
	calls    []string
	missing  []string // URLs that answer 404
}

fn (mut c Cdn) fetch(url string) ![]u8 {
	c.mu.lock()
	c.calls << url
	missing := url in c.missing
	versions := c.versions.clone()
	c.mu.unlock()
	if missing {
		return error('HTTP 404')
	}
	if url.ends_with('/api/versions.json') {
		return ('[' + versions.map('"${it}"').join(',') + ']').bytes()
	}
	if url.contains('/docs/lol/queues.json') {
		return os.read_bytes(os.join_path(testdata, 'queues.json'))
	}
	if url.ends_with('/cherry-augments.json') {
		locale := if url.contains('/es_mx/') { 'es_MX' } else { 'en_US' }
		return os.read_bytes(os.join_path(testdata, locale, 'cherry-augments.json'))
	}
	if url.contains('/data/') {
		locale := url.all_after('/data/').all_before('/')
		return os.read_bytes(os.join_path(testdata, locale, url.all_after_last('/')))
	}
	return 'img:${url}'.bytes()
}

fn (mut c Cdn) count(part string) int {
	c.mu.lock()
	defer {
		c.mu.unlock()
	}
	return c.calls.filter(it.contains(part)).len
}

fn new_test_syncer(mut cdn Cdn, o SyncOptions) (&Syncer, string) {
	dir := os.join_path(os.vtmp_dir(), 'atreus-static-${os.getpid()}-${cdn.versions[0]}')
	os.rmdir_all(dir) or {}
	mut store := new_store(dir)
	return new_syncer(mut store, fn [mut cdn] (url string) ![]u8 {
		return cdn.fetch(url)
	}, o), dir
}

fn test_a_new_patch_is_ingested_and_works_offline() ! {
	mut cdn := &Cdn{}
	mut s, dir := new_test_syncer(mut cdn, SyncOptions{})
	defer {
		os.rmdir_all(dir) or {}
	}
	res := s.sync()!
	assert res.patch == '16.24.1' && res.ingested
	assert res.failed.len == 0, res.failed.str()
	assert s.store.current()? == '16.24.1'
	// Lookups read the disk only.
	mut store := new_store(dir)
	es := store.data('', 'es_MX')!
	en := store.data('', 'en_US')!
	assert es.champion(62)?.name == 'Wukong' && es.champion(62)?.id == 'MonkeyKing'
	assert es.tree(8100)?.name == 'Dominación' && en.tree(8100)?.name == 'Domination'
	assert es.spells[4].name == 'Destello' && en.spells[4].name == 'Flash'
	assert en.queues[420].description != ''
	assert es.search('wu', 5).map(it.id) == ['MonkeyKing']
	// Images are on disk where the renderer looks for them.
	ahri := es.champion(103)?
	assert os.exists(store.champion_square('16.24.1', ahri))
	assert os.exists(store.splash(ahri, 0))
	assert os.exists(store.emblem('GOLD'))
	assert os.exists(store.item_icon('16.24.1', 1001))
	assert os.exists(store.rune_icon('16.24.1', es.tree(8100)?.icon))
	assert os.ls(dir)!.filter(it.ends_with('.tmp')) == []
}

@[heap]
struct Once {
mut:
	mu   &sync.Mutex = sync.new_mutex()
	done bool
}

// The bot and the worker start on an empty volume together: whoever finishes second must not
// remove the patch the other installed.
fn test_two_processes_ingesting_at_once_keep_the_patch() ! {
	mut cdn := &Cdn{}
	mut first, dir := new_test_syncer(mut cdn, SyncOptions{})
	defer {
		os.rmdir_all(dir) or {}
	}
	mut once := &Once{}
	mut store := new_store(dir)
	// The second process is halfway through its images when the first one finishes.
	mut second := new_syncer(mut store, fn [mut cdn, mut first, mut once] (url string) ![]u8 {
		if url.contains('/img/champion/') {
			once.mu.lock()
			run := !once.done
			once.done = true
			once.mu.unlock()
			if run {
				first.sync()!
			}
		}
		return cdn.fetch(url)
	}, SyncOptions{})
	res := second.sync()!
	assert res.failed.len == 0, res.failed.str()
	assert once.done
	assert store.current()? == '16.24.1'
	ahri := store.data('', 'en_US')!.champion(103)?
	assert os.exists(store.champion_square('16.24.1', ahri))
	assert os.ls(dir)!.filter(it.ends_with('.tmp')) == []
}

fn test_a_second_sync_downloads_nothing_new() ! {
	mut cdn := &Cdn{}
	mut s, dir := new_test_syncer(mut cdn, SyncOptions{})
	defer {
		os.rmdir_all(dir) or {}
	}
	s.sync()!
	before := cdn.calls.len
	res := s.sync()!
	assert !res.ingested && res.images == 0
	assert cdn.calls.len == before + 1, 'only versions.json: ${cdn.calls[before..]}'
}

fn test_the_previous_patch_is_kept_and_older_ones_removed() ! {
	mut cdn := &Cdn{
		versions: ['16.22.1']
	}
	mut s, dir := new_test_syncer(mut cdn, SyncOptions{})
	defer {
		os.rmdir_all(dir) or {}
	}
	s.sync()!
	cdn.versions = ['16.23.1', '16.22.1']
	s.sync()!
	cdn.versions = ['16.24.1', '16.23.1', '16.22.1']
	s.sync()!
	assert s.store.patches() == ['16.24.1', '16.23.1']
	assert s.store.current()? == '16.24.1'
	// Splash art and emblems are not versioned: fetched once.
	assert cdn.count('/splash/Ahri_0.jpg') == 1
}

fn test_a_failed_patch_keeps_the_current_one() ! {
	mut cdn := &Cdn{
		versions: ['16.23.1']
	}
	mut s, dir := new_test_syncer(mut cdn, SyncOptions{})
	defer {
		os.rmdir_all(dir) or {}
	}
	s.sync()!
	cdn.versions = ['16.24.1', '16.23.1']
	cdn.missing = ['https://ddragon.leagueoflegends.com/cdn/16.24.1/img/champion/Ahri.png']
	if _ := s.sync() {
		assert false, 'a missing square fails the patch'
	} else {
		assert err.msg().contains('16.24.1')
	}
	assert s.store.current()? == '16.23.1', '${s.store.current()} ${s.store.patches()}'
	assert s.store.patches() == ['16.23.1']
	// Next time it works.
	cdn.missing = []
	s.sync()!
	assert s.store.current()? == '16.24.1'
}

fn test_emblems_go_through_the_prepare_hook() ! {
	mut cdn := &Cdn{}
	mut seen := &Seen{}
	mut s, dir := new_test_syncer(mut cdn, SyncOptions{
		prepare: fn [mut seen] (kind string, data []u8, dst string) ! {
			seen.mu.lock()
			seen.kinds << kind
			seen.mu.unlock()
			os.write_file(dst, 'prepared')!
		}
	})
	defer {
		os.rmdir_all(dir) or {}
	}
	s.sync()!
	assert os.read_file(s.store.emblem('iron'))! == 'prepared'
	assert seen.kinds.filter(it == 'emblem').len == tiers.len
}

fn test_profile_icons_are_fetched_once_when_needed() ! {
	mut cdn := &Cdn{}
	mut s, dir := new_test_syncer(mut cdn, SyncOptions{})
	defer {
		os.rmdir_all(dir) or {}
	}
	s.profile_icon(29) or { assert err.msg().contains('not synced') }
	s.sync()!
	a := s.profile_icon(29)!
	b := s.profile_icon(29)!
	assert a == b && os.exists(a)
	assert cdn.count('/profileicon/29.png') == 1
}

fn test_versions_sort_numerically() {
	assert compare_versions('16.9.1', '16.10.1') < 0
	assert compare_versions('16.24.1', '16.24.1') == 0
	assert locale_for('es-419') == 'es_MX' && locale_for('en-US') == 'en_US'
}

@[heap]
struct Seen {
mut:
	mu    &sync.Mutex = sync.new_mutex()
	kinds []string
}

// Champion details come with the sync, with the ability icons, and are read on first use.
fn test_champion_details_and_ability_icons() ! {
	mut cdn := &Cdn{}
	mut s, dir := new_test_syncer(mut cdn, SyncOptions{})
	defer {
		os.rmdir_all(dir) or {}
	}
	res := s.sync()!
	assert res.failed.len == 0, res.failed.str()
	mut store := new_store(dir)
	es := store.details('', 'es_MX')!
	ahri := es.champions[103] or { return error('no Ahri') }
	assert ahri.title == 'la Vastaya de Nueve Colas' && ahri.partype == 'Maná'
	assert ahri.info.difficulty == 5 && ahri.stats.hp == 590 && ahri.stats.attackrange == 550
	assert ahri.spells.len == 4 && ahri.spells[0].cost_burn == '55/65/75/85/95'
	assert ahri.spells[3].cooldown_burn == '140/120/100'
	assert ahri.skins[0].name == 'default' && ahri.skins.len == 4
	assert !ahri.skins[1].is_chroma() && ahri.skins[3].is_chroma()
	assert os.exists(store.ability_icon('16.24.1', ahri.spells[0]))
	assert os.exists(store.passive_icon('16.24.1', ahri.passive))
	// The next sync fetches nothing.
	before := cdn.calls.len
	s.sync()!
	assert cdn.calls.len == before + 1
	// Patches synced before the details existed get them on the next sync.
	os.rm(store.details_file('16.24.1', 'en_US'))!
	s.sync()!
	assert os.exists(store.details_file('16.24.1', 'en_US'))
	// Skins other than the base one are fetched when first shown.
	file := s.skin_splash('Ahri', 1)!
	assert os.exists(file) && s.skin_splash('Ahri', 1)! == file
	assert cdn.count('Ahri_1.jpg') == 1
}

fn test_plain_text() {
	assert plain_text('Heals.<br>Heals <b>more</b> .') == 'Heals. Heals more.'
}

// Items carry their recipe, gold and stat lines; runes know their tree and row.
fn test_items_and_runes() ! {
	es := parse('16.24.1', 'es_MX', os.read_file(os.join_path(testdata, 'es_MX', 'champion.json'))!,
		os.read_file(os.join_path(testdata, 'es_MX', 'item.json'))!, os.read_file(os.join_path(testdata,
			'es_MX', 'runesReforged.json'))!, os.read_file(os.join_path(testdata, 'es_MX', 'summoner.json'))!,
		'[]')!
	ie := es.items[3031] or { return error('no Infinity Edge') }
	assert ie.name == 'Filo del Infinito' && ie.gold.total == 3500 && ie.gold.base == 725
	assert ie.builds_from == ['1038', '1037', '1018'] && ie.on_rift()
	parts := ie.builds_from.map(es.items[it.int()] or { Item{} }.gold.total)
	mut sum := ie.gold.base
	for g in parts {
		sum += g
	}
	assert sum == ie.gold.total, 'the recipe adds up'
	stats := ie.stats()
	assert stats.len == 3 && stats[0].value == '75' && stats[0].label == 'Daño de Ataque'
	assert stats[1].value == '25%'
	name, text := (es.items[2003] or { Item{} }).effect()
	assert name == 'Voracidad' && text.contains('120 de Vida'), '${name}: ${text}'
	assert es.search_items('filo', 5) == [3031]
	assert es.search_items('', 50).len == es.items.values().filter(it.on_rift()).len
	tree, row := es.rune_place(8112)?
	assert tree.name == 'Dominación' && row == 0
	assert es.search_runes('electro', 5).map(it.id) == [8112]
}

fn note_champ(cd string, armor f64, as_ f64) string {
	return '{"data":{"Ahri":{"id":"Ahri","name":"Ahri","stats":{"hp":590,"armor":${armor},"attackspeed":${as_}},"spells":[{"cooldownBurn":"${cd}","costBurn":"55/65/75/85/95","rangeBurn":"880"},{"cooldownBurn":"9","costBurn":"40","rangeBurn":"725"}]},"Jinx":{"id":"Jinx","name":"Jinx","stats":{"hp":630},"spells":[]}}}'
}

fn note_item(id string, name string, gold int, ad string, extra string) string {
	return '"${id}":{"name":"${name}","gold":{"total":${gold},"purchasable":true},"maps":{"11":true},"description":"<mainText><stats><attention>${ad}</attention> Attack Damage${extra}</stats></mainText>"}'
}

// Patch notes (#41): numbers that changed, each with the side it helps.
fn test_patch_notes_diff() ! {
	old := PatchFiles{
		champion_full: note_champ('7/6.5/6/5.5/5', 21, 0.668)
		items:         '{"data":{' + note_item('3031', 'Infinity Edge', 3450, '65', '') + ',' +
			note_item('1038', 'B. F. Sword', 1300, '40', '') + ',' +
			note_item('9999', 'Old Blade', 1000, '10', '') + '}}'
	}
	new := PatchFiles{
		champion_full: note_champ('8/7.5/7/6.5/6', 24, 0.668)
		items:         '{"data":{' + note_item('3031', 'Infinity Edge', 3500, '70', '<br><attention>25%</attention> Critical Strike Chance') +
			',' + note_item('1038', 'B. F. Sword', 1300, '40', '') + ',' +
			note_item('6000', 'New Blade', 900, '15', '') + '}}'
		names:         '{"data":{"Ahri":{"name":"Ahri"},"Jinx":{"name":"Jinx"}}}'
	}
	n := diff_patch('16.24.1', '16.23.1', 'en_US', old, new)!
	assert n.champions.len == 1, 'Jinx did not change'
	ahri := n.champions[0]
	assert ahri.changes.len == 2
	assert ahri.changes[0] == Change{
		field:  'cooldown'
		slot:   'Q'
		before: '7–5'
		after:  '8–6'
		sign:   -1
	}
	assert ahri.changes[1] == Change{
		field:  'stat.armor'
		before: '21'
		after:  '24'
		sign:   1
	}
	assert ahri.verdict() == 0, 'mixed'
	assert n.items.map(it.name) == ['Infinity Edge', 'New Blade', 'Old Blade']
	ie := n.items[0]
	assert ie.changes.map(it.field) == ['gold', 'item.stat', 'item.stat']
	assert ie.changes[0].sign == -1 && ie.changes[1].after == '70' && ie.changes[1].sign == 1
	assert ie.changes[2].label == 'Critical Strike Chance' && ie.changes[2].before == ''
	assert n.items[1].changes[0].field == 'new' && n.items[2].changes[0].field == 'removed'
	assert short_patch('16.24.1') == '16.24' && burn_range('9') == '9'
	assert compare_burns('5', '5') == none
	// Flat and percent versions of a stat are two stats.
	pen := '<attention>18</attention> Magic Penetration<br><attention>8%</attention> Magic Penetration'
	shoes := Item{
		description: '<stats>${pen}</stats>'
	}
	assert item_changes(shoes, shoes).len == 0
	assert item_changes(shoes, Item{
		description: '<stats>${pen.replace('18<', '20<')}</stats>'
	})[0].before == '18'
}

// The sync keeps notes for the newest patches; they stay after the patch data is pruned.
fn test_the_sync_writes_patch_notes() ! {
	mut cdn := &Cdn{
		versions: ['16.24.1', '16.23.1', '16.22.1', '16.21.1']
	}
	mut s, dir := new_test_syncer(mut cdn, SyncOptions{})
	defer {
		os.rmdir_all(dir) or {}
	}
	res := s.sync()!
	assert res.notes == 6, '3 patches × 2 locales: ${res.failed}'
	assert s.store.notes_patches() == ['16.24.1', '16.23.1', '16.22.1']
	n := s.store.notes('16.24.1', 'es_MX')!
	assert n.previous == '16.23.1' && n.seen != '' && n.champions.len == 0
	assert s.store.notes('16.22.1', 'en_US')!.seen == '', 'backfilled'
	calls := cdn.calls.len
	assert s.sync()!.notes == 0
	assert cdn.calls.len == calls + 1
}

// Arena's augments (#32): names in both languages, rarities and icons, from the client's list.
fn test_augments() ! {
	mut cdn := &Cdn{}
	mut s, dir := new_test_syncer(mut cdn, SyncOptions{})
	defer {
		os.rmdir_all(dir) or {}
	}
	s.sync()!
	mut store := new_store(dir)
	es := store.augments('es_MX')!
	en := store.augments('en_US')!
	forma := es.get(1344) or { return error('no 1344') }
	assert forma.name == 'Forma Final' && forma.rarity() == .prismatic
	assert en.get(1344)?.name == 'Final Form'
	assert en.get(93)?.rarity() == .silver && en.get(390)?.rarity() == .gold
	assert en.get(340)?.rarity() == .other, 'a stat anvil'
	assert en.get(999999) == none
	for _, a in en.by_id {
		assert os.exists(store.augment_icon(a)), a.name
	}
	// Two icons of the same name in different directories are two files.
	a, b := en.get(108)?, en.get(1108)?
	assert store.augment_icon(a) != store.augment_icon(b)
	assert cdn.count('/default/assets/ux/cherry/augments/icons/selfdestruct_small.png') == 1
	assert cdn.count('/default/assets/maps/particles/kiwi/selfdestruct_small.png') == 1
}

// The lists are refreshed after a day, and a running bot reads the new file. When CommunityDragon
// fails or answers something else, the list on disk stays.
fn test_augments_are_refreshed_daily() ! {
	mut cdn := &Cdn{}
	mut s, dir := new_test_syncer(mut cdn, SyncOptions{})
	defer {
		os.rmdir_all(dir) or {}
	}
	s.sync()!
	mut store := new_store(dir)
	assert store.augments('en_US')!.by_id.len > 1
	old := time.now().unix() - 2 * augments_age
	for locale in locales {
		os.utime(store.augments_file(locale), int(old), int(old))!
	}
	list := 'https://raw.communitydragon.org/latest/plugins/rcp-be-lol-game-data/global/default/v1/cherry-augments.json'
	cdn.missing = [list]
	res := s.sync()!
	assert res.failed.len == 1 && res.failed[0].starts_with('augments en_US'), res.failed.str()
	assert store.augments('en_US')!.by_id.len > 1, 'the old list stays'
	assert cdn.count('/es_mx/v1/cherry-augments.json') == 2, 'the other language was refreshed'
	cdn.missing = []
	s.sync()!
	assert cdn.count('/default/v1/cherry-augments.json') == 3
	os.write_file(store.augments_file('en_US'), '[{"id":7,"nameTRA":"New one","rarity":"kGold"}]')!
	os.utime(store.augments_file('en_US'), int(old) + 1, int(old) + 1)!
	assert store.augments('en_US')!.get(7)?.name == 'New one', 'a newer file is read again'
	for bad in ['[]', '<html>'] {
		if _ := parse_augments(bad, 0) {
			assert false, bad
		}
	}
}

// A path in the list cannot write outside the directory of the augments.
fn test_augment_icons_stay_in_their_directory() {
	store := new_store('/data')
	a := Augment{
		icon_path: '/lol-game-data/assets/../../../etc/passwd'
	}
	assert os.dir(store.augment_icon(a)) == '/data/augments'
}
