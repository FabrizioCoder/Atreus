module staticdata

import json2
import os
import time

// Patch notes (#41) from Data Dragon: what changed between two patches in numbers Riot
// publishes (champion base stats, ability cooldowns, costs and ranges, item prices and stats),
// sorted into buffs, nerfs and adjustments. Text-only changes are not detected; the card links
// to Riot's notes for the rest.

// Change is one number that changed. `field` says which: 'stat.<key>' (a champion stat),
// 'cooldown', 'cost' or 'range' (of the ability in `slot`), 'gold', 'item.stat' (named by
// `label`, in the notes' language), 'new' or 'removed'.
pub struct Change {
pub:
	field  string
	slot   string // 'Q', 'W', 'E', 'R'
	label  string
	before string
	after  string
	sign   int // +1 better for players of it, -1 worse, 0 neither
}

// Subject is a champion or item with its changes.
pub struct Subject {
pub:
	kind    string // 'champion', 'item'
	id      string // 'Ahri' (champion ID), '3031' (item ID)
	name    string
	changes []Change
}

// verdict: +1 every change helps, -1 every change hurts, 0 mixed or neither.
pub fn (s Subject) verdict() int {
	up := s.changes.any(it.sign > 0)
	down := s.changes.any(it.sign < 0)
	return if up && !down {
		1
	} else if down && !up {
		-1
	} else {
		0
	}
}

pub struct PatchNotes {
pub:
	patch     string // '16.24.1'
	previous  string
	locale    string
	seen      string // the day the sync first saw the patch, '2026-12-02'; empty when backfilled
	champions []Subject
	items     []Subject
}

// short is the patch as players say it: 16.24.1 is 16.24.
pub fn short_patch(patch string) string {
	parts := patch.split('.')
	return if parts.len >= 2 { '${parts[0]}.${parts[1]}' } else { patch }
}

// PatchFiles are the Data Dragon files of one patch the notes are computed from.
pub struct PatchFiles {
pub:
	champion_full string // championFull.json, any locale: numbers only
	items         string // item.json in the notes' locale
	names         string // champion.json in the notes' locale, for names
}

struct NoteChampionFile {
	data map[string]NoteChampion
}

struct NoteChampion {
	id     string
	name   string
	stats  map[string]f64
	spells []NoteSpell
}

struct NoteSpell {
	cooldown_burn string @[json: 'cooldownBurn']
	cost_burn     string @[json: 'costBurn']
	range_burn    string @[json: 'rangeBurn']
}

struct NoteNames {
	data map[string]NoteName
}

struct NoteName {
	name string
}

struct NoteItems {
	data map[string]Item
}

// The champion stats compared, in the order they are listed.
pub const note_stats = ['hp', 'hpperlevel', 'mp', 'mpperlevel', 'armor', 'armorperlevel', 'spellblock',
	'spellblockperlevel', 'attackdamage', 'attackdamageperlevel', 'attackspeed', 'attackspeedperlevel',
	'movespeed', 'attackrange', 'hpregen', 'hpregenperlevel', 'mpregen', 'mpregenperlevel']

const slots = ['Q', 'W', 'E', 'R']

// number writes a stat without trailing zeros: 0.625, 39, 4.2.
fn number(v f64) string {
	mut s := '${v:.3f}'
	s = s.trim_right('0')
	return s.trim_right('.')
}

fn burn_values(burn string) []f64 {
	return burn.split('/').map(it.trim_space().f64())
}

// compare_burns: -1 when `after` is lower at every rank it differs, +1 higher, 0 mixed or
// same; none when nothing changed or the ranks do not line up.
fn compare_burns(before string, after string) ?int {
	if before == after || before == '' || after == '' {
		return none
	}
	a := burn_values(before)
	b := burn_values(after)
	if a.len != b.len {
		return 0
	}
	mut lower, mut higher := false, false
	for i in 0 .. a.len {
		if b[i] < a[i] {
			lower = true
		} else if b[i] > a[i] {
			higher = true
		}
	}
	if !lower && !higher {
		return none
	}
	return if lower && !higher {
		-1
	} else if higher && !lower {
		1
	} else {
		0
	}
}

// burn_range shows ranks as their ends: '11/10/9/8/7' is '11–7', '7/7/7' is '7'.
pub fn burn_range(burn string) string {
	parts := burn.split('/').map(it.trim_space())
	if parts.len == 0 {
		return burn
	}
	if parts.all(it == parts[0]) {
		return parts[0]
	}
	return '${parts[0]}–${parts.last()}'
}

fn champion_changes(old NoteChampion, new NoteChampion) []Change {
	mut out := []Change{}
	for i, sp in new.spells {
		if i >= slots.len || i >= old.spells.len {
			break
		}
		was := old.spells[i]
		// Lower cooldowns and costs help; a longer range helps.
		for field, pair in {
			'cooldown': [was.cooldown_burn, sp.cooldown_burn]
			'cost':     [was.cost_burn, sp.cost_burn]
			'range':    [was.range_burn, sp.range_burn]
		} {
			if d := compare_burns(pair[0], pair[1]) {
				out << Change{
					field:  field
					slot:   slots[i]
					before: burn_range(pair[0])
					after:  burn_range(pair[1])
					sign:   if field == 'range' { d } else { -d }
				}
			}
		}
	}
	for key in note_stats {
		a := old.stats[key] or { continue }
		b := new.stats[key] or { continue }
		if number(a) == number(b) {
			continue
		}
		out << Change{
			field:  'stat.${key}'
			before: number(a)
			after:  number(b)
			sign:   if b > a { 1 } else { -1 }
		}
	}
	return out
}

fn stat_value(v string) f64 {
	return v.replace(',', '').trim_right('%').f64()
}

// same_stat: an item can give a stat both flat and as a percentage (Magic Penetration 8 and
// 8%), so a stat is its label and its kind.
fn same_stat(a ItemStat, b ItemStat) bool {
	return a.label == b.label && a.value.ends_with('%') == b.value.ends_with('%')
}

fn item_changes(old Item, new Item) []Change {
	mut out := []Change{}
	if old.gold.total != new.gold.total {
		out << Change{
			field:  'gold'
			before: old.gold.total.str()
			after:  new.gold.total.str()
			sign:   if new.gold.total < old.gold.total { 1 } else { -1 }
		}
	}
	was := old.stats()
	now := new.stats()
	for st in now {
		prev := was.filter(same_stat(it, st))
		if prev.len == 0 {
			out << Change{
				field: 'item.stat'
				label: st.label
				after: st.value
				sign:  1
			}
			continue
		}
		if prev[0].value == st.value {
			continue
		}
		out << Change{
			field:  'item.stat'
			label:  st.label
			before: prev[0].value
			after:  st.value
			sign:   if stat_value(st.value) > stat_value(prev[0].value) { 1 } else { -1 }
		}
	}
	for st in was {
		if !now.any(same_stat(it, st)) {
			out << Change{
				field:  'item.stat'
				label:  st.label
				before: st.value
				sign:   -1
			}
		}
	}
	return out
}

fn rift_item(it Item) bool {
	return it.on_rift() && it.name != '' && it.required_champion == ''
}

// diff_patch compares two patches. Champions and items come back with their changes, the
// most changed first.
pub fn diff_patch(patch string, previous string, locale string, old PatchFiles, new PatchFiles) !PatchNotes {
	old_champs := json2.decode[NoteChampionFile](old.champion_full)!.data
	new_champs := json2.decode[NoteChampionFile](new.champion_full)!.data
	names := if new.names != '' {
		json2.decode[NoteNames](new.names)!.data
	} else {
		map[string]NoteName{}
	}
	mut champions := []Subject{}
	for id, c in new_champs {
		name := if n := names[id] { n.name } else { c.name }
		was := old_champs[id] or {
			champions << Subject{
				kind:    'champion'
				id:      id
				name:    name
				changes: [Change{
					field: 'new'
				}]
			}
			continue
		}
		changes := champion_changes(was, c)
		if changes.len > 0 {
			champions << Subject{
				kind:    'champion'
				id:      id
				name:    name
				changes: changes
			}
		}
	}
	old_items := json2.decode[NoteItems](old.items)!.data
	new_items := json2.decode[NoteItems](new.items)!.data
	mut items := []Subject{}
	for id, it in new_items {
		if !rift_item(it) {
			continue
		}
		was := old_items[id] or {
			items << Subject{
				kind:    'item'
				id:      id
				name:    it.name
				changes: [Change{
					field: 'new'
				}]
			}
			continue
		}
		changes := if rift_item(was) {
			item_changes(was, it)
		} else {
			[Change{
				field: 'new'
			}]
		}
		if changes.len > 0 {
			items << Subject{
				kind:    'item'
				id:      id
				name:    it.name
				changes: changes
			}
		}
	}
	for id, it in old_items {
		if rift_item(it) && !(new_items[id] or { Item{} }).on_rift() {
			items << Subject{
				kind:    'item'
				id:      id
				name:    it.name
				changes: [Change{
					field: 'removed'
				}]
			}
		}
	}
	by_size := fn (a &Subject, b &Subject) int {
		if a.changes.len != b.changes.len {
			return b.changes.len - a.changes.len
		}
		return if a.name < b.name {
			-1
		} else if a.name > b.name {
			1
		} else {
			0
		}
	}
	champions.sort_with_compare(by_size)
	items.sort_with_compare(by_size)
	return PatchNotes{
		patch:     patch
		previous:  previous
		locale:    locale
		champions: champions
		items:     items
	}
}

// notes_file is where the notes of a patch are kept. They outlive the patch's data, which only
// the current and previous patches keep.
pub fn (s &Store) notes_file(patch string, locale string) string {
	return os.join_path(s.dir, 'notes', patch, '${locale}.json')
}

// notes reads the notes of a patch, computed by the sync.
pub fn (s &Store) notes(patch string, locale string) !PatchNotes {
	return json2.decode[PatchNotes](os.read_file(s.notes_file(patch, locale))!)!
}

// notes_patches lists the patches with notes, newest first.
pub fn (s &Store) notes_patches() []string {
	mut out := (os.ls(os.join_path(s.dir, 'notes')) or { [] }).filter(it.len > 0
		&& it[0].is_digit())
	out.sort_with_compare(fn (a &string, b &string) int {
		return compare_versions(*b, *a)
	})
	return out
}

// notes_backfill is how many patches get notes when the store has none: the current one and
// the two before it.
const notes_backfill = 3

// patch_notes computes the notes of the newest patches that have none. Each needs its own and
// its predecessor's files, fetched into memory: about 4 MB per patch version, once.
fn (mut s Syncer) patch_notes(versions []string) (int, []string) {
	mut done := 0
	mut failed := []string{}
	mut files := map[string]PatchFiles{} // '<patch>/<locale>'
	for i in 0 .. notes_backfill {
		if i + 1 >= versions.len {
			break
		}
		patch, previous := versions[i], versions[i + 1]
		for locale in locales {
			if os.exists(s.store.notes_file(patch, locale)) {
				continue
			}
			new := s.notes_files(patch, locale, mut files) or {
				failed << 'notes ${patch} ${locale}: ${err}'
				continue
			}
			old := s.notes_files(previous, locale, mut files) or {
				failed << 'notes ${previous} ${locale}: ${err}'
				continue
			}
			mut notes := diff_patch(patch, previous, locale, old, new) or {
				failed << 'notes ${patch} ${locale}: ${err}'
				continue
			}
			if i == 0 {
				// The newest patch was just released: today is its day.
				notes = PatchNotes{
					...notes
					seen: time.utc().ymmdd()
				}
			}
			dst := s.store.notes_file(patch, locale)
			os.mkdir_all(os.dir(dst)) or {
				failed << err.msg()
				continue
			}
			os.write_file(dst + '.tmp', json2.encode(notes)) or {
				failed << err.msg()
				continue
			}
			os.rename(dst + '.tmp', dst) or {
				failed << err.msg()
				continue
			}
			done++
		}
	}
	return done, failed
}

fn (mut s Syncer) notes_files(patch string, locale string, mut cache map[string]PatchFiles) !PatchFiles {
	key := '${patch}/${locale}'
	if f := cache[key] {
		return f
	}
	full_key := '${patch}/full'
	full := if f := cache[full_key] {
		f.champion_full
	} else {
		(s.fetch)('${s.ddragon}/cdn/${patch}/data/en_US/championFull.json')!.bytestr()
	}
	cache[full_key] = PatchFiles{
		champion_full: full
	}
	f := PatchFiles{
		champion_full: full
		items:         (s.fetch)('${s.ddragon}/cdn/${patch}/data/${locale}/item.json')!.bytestr()
		names:         (s.fetch)('${s.ddragon}/cdn/${patch}/data/${locale}/champion.json')!.bytestr()
	}
	cache[key] = f
	return f
}
