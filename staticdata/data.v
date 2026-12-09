// Package staticdata: Data Dragon and CommunityDragon data (champions, items, runes, spells,
// queues) and images, synced per patch to local disk and read from there (#20).
module staticdata

import json2

pub const locales = ['en_US', 'es_MX']

// locale_for maps a Discord locale to the Data Dragon locale whose names we show.
pub fn locale_for(discord_locale string) string {
	return if discord_locale.starts_with('es') { 'es_MX' } else { 'en_US' }
}

pub struct Image {
pub:
	full string
}

pub struct Champion {
pub:
	id    string // 'MonkeyKing': file names and URLs
	key   string // '62': the number match-v5 and mastery use
	name  string // 'Wukong', localized
	title string
	tags  []string
	image Image
}

pub fn (c Champion) number() int {
	return c.key.int()
}

pub struct Item {
pub:
	name        string
	image       Image
	gold        ItemGold
	description string // markup: <stats>…</stats>, then actives and passives
	plaintext   string
	builds_from []string @[json: 'from'] // component IDs, repeated when needed twice
	builds_into []string @[json: 'into']
	tags        []string
	maps        map[string]bool // map ID → available; 11 is Summoner's Rift
	in_store    ?bool @[json: 'inStore']
	// required_champion is set on items only one champion gets (Gangplank's upgrades).
	required_champion string @[json: 'requiredChampion']
}

pub struct ItemGold {
pub:
	base        int // the combine cost
	total       int
	sell        int
	purchasable bool
}

// on_rift: bought on Summoner's Rift, in the store, not a mode or champion variant.
pub fn (it Item) on_rift() bool {
	return it.gold.purchasable && it.maps['11'] && (it.in_store or { true })
}

pub struct ItemStat {
pub:
	value string // '75', '25%'
	label string // 'Daño de Ataque'
}

// stats reads the <stats> block of the description: '<attention>75</attention> de Daño de
// Ataque<br>…'.
pub fn (it Item) stats() []ItemStat {
	block := it.description.find_between('<stats>', '</stats>')
	mut out := []ItemStat{}
	for line in block.split('<br>') {
		value := line.find_between('<attention>', '</attention>').trim_space()
		if value == '' {
			continue
		}
		mut label := plain_text(line.all_after('</attention>'))
		if label.starts_with('de ') {
			label = label[3..]
		}
		out << ItemStat{value, label}
	}
	return out
}

// effect is the first active or passive after the stats: its name and plain text.
pub fn (it Item) effect() (string, string) {
	rest := it.description.all_after('</stats>')
	for tag in ['passive', 'active'] {
		if rest.contains('<${tag}>') {
			name := plain_text(rest.find_between('<${tag}>', '</${tag}>'))
			after := rest.all_after('</${tag}>')
			mut text := after
			for next in ['<passive>', '<active>'] {
				if text.contains(next) {
					text = text.all_before(next)
				}
			}
			return name, plain_text(text.replace('</mainText>', ''))
		}
	}
	return '', ''
}

// search_items finds items on the Rift by name for autocomplete, without repeated names.
pub fn (d &Data) search_items(q string, limit int) []int {
	needle := fold(q)
	mut first := []int{}
	mut rest := []int{}
	mut seen := map[string]bool{}
	mut ids := d.items.keys()
	ids.sort(a < b)
	for id in ids {
		it := d.items[id] or { continue }
		if !it.on_rift() || it.name in seen {
			continue
		}
		name := fold(it.name)
		if name.starts_with(needle) {
			seen[it.name] = true
			first << id
		} else if name.contains(needle) {
			seen[it.name] = true
			rest << id
		}
	}
	first.sort_with_compare(fn [d] (a &int, b &int) int {
		return compare_strings(d.items[*a] or { Item{} }.name, d.items[*b] or { Item{} }.name)
	})
	rest.sort_with_compare(fn [d] (a &int, b &int) int {
		return compare_strings(d.items[*a] or { Item{} }.name, d.items[*b] or { Item{} }.name)
	})
	first << rest
	return first#[..limit]
}

// search_runes finds runes by name, keystones first.
pub fn (d &Data) search_runes(q string, limit int) []Rune {
	needle := fold(q)
	mut out := []Rune{}
	for t in d.trees {
		for slot in t.slots {
			for r in slot.runes {
				if fold(r.name).contains(needle) {
					out << r
				}
			}
		}
	}
	return out#[..limit]
}

// rune_place is the tree of a rune and its row: 0 for keystones.
pub fn (d &Data) rune_place(id int) ?(RuneTree, int) {
	for t in d.trees {
		for i, slot in t.slots {
			for r in slot.runes {
				if r.id == id {
					return t, i
				}
			}
		}
	}
	return none
}

pub struct RuneTree {
pub:
	id    int
	key   string
	icon  string // perk-images/Styles/7200_Domination.png
	name  string
	slots []RuneSlot
}

pub struct RuneSlot {
pub:
	runes []Rune
}

pub struct Rune {
pub:
	id         int
	key        string
	icon       string
	name       string
	short_desc string @[json: 'shortDesc']
}

pub struct Spell {
pub:
	id    string // 'SummonerFlash'
	key   string // '4'
	name  string
	image Image
	modes []string // 'CLASSIC' for Summoner's Rift
}

pub struct Queue {
pub:
	queue_id    int    @[json: 'queueId']
	map_name    string @[json: 'map']
	description string
}

struct DataFile[T] {
	version string
	data    map[string]T
}

// Data is one patch in one locale, indexed for lookups.
pub struct Data {
pub:
	version string
	locale  string
pub mut:
	champions map[int]Champion // by number
	items     map[int]Item
	trees     []RuneTree
	runes     map[int]Rune
	spells    map[int]Spell
	queues    map[int]Queue
}

// parse builds Data from the JSON files of one locale.
pub fn parse(version string, locale string, champion string, item string, runes string, summoner string, queues string) !Data {
	mut d := Data{
		version: version
		locale:  locale
	}
	for _, c in json2.decode[DataFile[Champion]](champion)!.data {
		d.champions[c.number()] = c
	}
	for id, it in json2.decode[DataFile[Item]](item)!.data {
		d.items[id.int()] = it
	}
	d.trees = json2.decode[[]RuneTree](runes)!
	for t in d.trees {
		for slot in t.slots {
			for r in slot.runes {
				d.runes[r.id] = r
			}
		}
	}
	for _, s in json2.decode[DataFile[Spell]](summoner)!.data {
		d.spells[s.key.int()] = s
	}
	for q in json2.decode[[]Queue](queues) or { []Queue{} } {
		d.queues[q.queue_id] = q
	}
	return d
}

pub fn (d &Data) champion(number int) ?Champion {
	return d.champions[number] or { return none }
}

// tree finds a rune tree by its ID (match-v5's perk style).
pub fn (d &Data) tree(id int) ?RuneTree {
	for t in d.trees {
		if t.id == id {
			return t
		}
	}
	return none
}

fn fold(s string) string {
	mut out := s.to_lower()
	for a, b in {
		'á': 'a'
		'é': 'e'
		'í': 'i'
		'ó': 'o'
		'ú': 'u'
		'ü': 'u'
		'ñ': 'n'
		"'": ''
		' ': ''
		'.': ''
		'&': ''
	} {
		out = out.replace(a, b)
	}
	return out
}

// search finds champions for autocomplete: names that start with `q` first, then names that
// contain it, ignoring case, accents, spaces and apostrophes ("kog" finds Kog'Maw).
pub fn (d &Data) search(q string, limit int) []Champion {
	needle := fold(q)
	mut first := []Champion{}
	mut rest := []Champion{}
	for _, c in d.champions {
		name := fold(c.name)
		if name.starts_with(needle) || fold(c.id).starts_with(needle) {
			first << c
		} else if name.contains(needle) {
			rest << c
		}
	}
	first.sort(a.name < b.name)
	rest.sort(a.name < b.name)
	first << rest
	return first#[..limit]
}
