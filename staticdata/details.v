module staticdata

import json2
import os

// Champion details for /champion, /abilities and /ultimatebravery (#35, #40): stats, abilities,
// skins and lore from Data Dragon's championFull.json. The file is ~2 MB per locale, so it is
// read only when a command first needs it, not with the rest of the data.

pub struct ChampionInfo {
pub:
	difficulty int
}

pub struct ChampionStats {
pub:
	hp          f64
	mp          f64
	armor       f64
	spellblock  f64
	movespeed   f64
	attackrange f64
}

pub struct AbilityData {
pub:
	id            string
	name          string
	description   string // may hold tags such as <br>: see plain_text
	cooldown_burn string @[json: 'cooldownBurn'] // '7' or '9/8/7/6/5'
	cost_burn     string @[json: 'costBurn']     // '55/65/75/85/95', '0'
	resource      string // '{{ cost }} de {{ abilityresourcename }}', 'Sin coste'
	maxrank       int
	image         Image
}

pub struct PassiveData {
pub:
	name        string
	description string
	image       Image
}

pub struct Skin {
pub:
	num         int
	name        string // 'default' for the base skin
	parent_skin int @[json: 'parentSkin'] // set on chromas, which have no splash of their own
}

// is_chroma: Data Dragon lists chromas among the skins.
pub fn (s Skin) is_chroma() bool {
	return s.parent_skin != 0
}

pub struct ChampionDetail {
pub:
	id      string
	key     string
	name    string
	title   string
	tags    []string
	partype string // the resource, localized: 'Maná', 'Energía', 'Ninguno'
	blurb   string
	info    ChampionInfo
	stats   ChampionStats
	spells  []AbilityData // Q, W, E, R
	passive PassiveData
	skins   []Skin
}

pub fn (c ChampionDetail) number() int {
	return c.key.int()
}

pub struct Details {
pub:
	version   string
	locale    string
	champions map[int]ChampionDetail // by number
}

pub fn parse_details(version string, locale string, full string) !Details {
	mut champions := map[int]ChampionDetail{}
	for _, c in json2.decode[DataFile[ChampionDetail]](full)!.data {
		champions[c.number()] = c
	}
	return Details{
		version:   version
		locale:    locale
		champions: champions
	}
}

// details loads a patch's champion details in a locale, once.
pub fn (mut s Store) details(patch string, locale string) !&Details {
	p := if patch != '' {
		patch
	} else {
		s.current() or { return error('static data: not synced yet') }
	}
	key := '${p}/${locale}'
	s.mu.rlock()
	if d := s.details_cache[key] {
		s.mu.runlock()
		return d
	}
	s.mu.runlock()
	d := &Details{
		...parse_details(p, locale, os.read_file(s.details_file(p, locale))!)!
	}
	s.mu.lock()
	s.details_cache[key] = d
	s.mu.unlock()
	return d
}

pub fn (s &Store) details_file(patch string, locale string) string {
	return os.join_path(s.dir, patch, locale, 'championFull.json')
}

pub fn (s &Store) ability_icon(patch string, a AbilityData) string {
	return os.join_path(s.dir, patch, 'img', 'spell', a.image.full)
}

pub fn (s &Store) passive_icon(patch string, p PassiveData) string {
	return os.join_path(s.dir, patch, 'img', 'passive', p.image.full)
}

pub fn (s &Store) skin_splash(id string, num int) string {
	return os.join_path(s.dir, 'splash', '${id}_${num}.jpg')
}

// plain_text drops Data Dragon's markup: tags become spaces, and runs of spaces one.
pub fn plain_text(s string) string {
	mut out := []u8{cap: s.len}
	mut in_tag := false
	for c in s.bytes() {
		if c == `<` {
			in_tag = true
			out << ` `
			continue
		}
		if c == `>` && in_tag {
			in_tag = false
			continue
		}
		if !in_tag {
			out << c
		}
	}
	return out.bytestr().split(' ').filter(it != '').join(' ').replace(' .', '.').replace(' ,',
		',')
}
