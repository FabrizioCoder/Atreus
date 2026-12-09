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
	name  string
	image Image
	gold  ItemGold
}

pub struct ItemGold {
pub:
	total int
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
