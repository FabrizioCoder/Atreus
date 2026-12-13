module staticdata

import json2
import obs
import os
import time

// Arena augments. Data Dragon does not have them: the names, rarities and icons come from the
// game client's own list, which CommunityDragon republishes. match-v5 gives only their IDs.

// The list is not tied to a Data Dragon patch, and CommunityDragon can be hours behind one, so
// it is fetched again once a day.
const augments_age = i64(24 * 3600) // seconds

pub enum Rarity {
	silver
	gold
	prismatic
	other // offers that are not a normal augment, such as a stat anvil
}

pub struct Augment {
pub:
	id   int
	name string @[json: 'nameTRA']
	// icon_path is the client's path: '/lol-game-data/assets/ASSETS/UX/Cherry/…/Vanish_small.png'.
	icon_path string @[json: 'augmentSmallIconPath']
	grade     string @[json: 'rarity'] // 'kSilver', 'kGold', 'kPrismatic', 'kEventChoice'
}

pub fn (a Augment) rarity() Rarity {
	return match a.grade {
		'kSilver' { .silver }
		'kGold' { .gold }
		'kPrismatic' { .prismatic }
		else { .other }
	}
}

fn (a Augment) asset() string {
	return a.icon_path.to_lower().trim_string_left('/lol-game-data/assets/')
}

// Augments are the augments in one locale, by ID.
@[heap]
pub struct Augments {
	read_from i64 // the file's modification time
pub:
	by_id map[int]Augment
}

pub fn (a &Augments) get(id int) ?Augment {
	return a.by_id[id] or { return none }
}

fn parse_augments(body string, modified i64) !Augments {
	mut by_id := map[int]Augment{}
	for a in json2.decode[[]Augment](body)! {
		by_id[a.id] = a
	}
	if by_id.len == 0 {
		return error('the list of augments is empty')
	}
	return Augments{
		read_from: modified
		by_id:     by_id
	}
}

pub fn (s &Store) augments_file(locale string) string {
	return os.join_path(s.dir, 'augments', '${locale}.json')
}

// augment_icon is the icon's file. Arena's and ARAM's icons share names, so the directory is
// part of the file name; without slashes, a path in the list cannot leave the directory.
pub fn (s &Store) augment_icon(a Augment) string {
	return os.join_path(s.dir, 'augments', a.asset().replace('/', '-'))
}

// augments reads the augments of a locale. The worker refreshes the file while the bot runs, so
// a newer file is read again.
pub fn (mut s Store) augments(locale string) !&Augments {
	file := s.augments_file(locale)
	modified := os.file_last_mod_unix(file)
	s.mu.rlock()
	if a := s.augments_cache[locale] {
		if a.read_from == modified {
			s.mu.runlock()
			return a
		}
	}
	s.mu.runlock()
	a := &Augments{
		...parse_augments(os.read_file(file)!, modified)!
	}
	s.mu.lock()
	s.augments_cache[locale] = a
	s.mu.unlock()
	return a
}

// sync_augments refreshes the lists older than a day and fetches the icons that are not on disk.
// When CommunityDragon is down the lists on disk stay.
fn (mut s Syncer) sync_augments() (int, []string) {
	mut failed := []string{}
	fresh := time.now().unix() - augments_age
	for locale in locales {
		dst := s.store.augments_file(locale)
		if os.exists(dst) && os.file_last_mod_unix(dst) > fresh {
			continue
		}
		s.fetch_augments(locale, dst) or { failed << 'augments ${locale}: ${err.msg()}' }
	}
	list := s.store.augments('en_US') or { return 0, failed }
	mut jobs := map[string]Download{}
	for _, a in list.by_id {
		dst := s.store.augment_icon(a)
		if a.icon_path != '' && dst !in jobs && !os.exists(dst) {
			jobs[dst] = Download{'${s.cdragon}/plugins/rcp-be-lol-game-data/global/default/${a.asset()}', dst, ''}
		}
	}
	n, more := s.download_all(jobs.values())
	failed << more
	return n, failed
}

fn (s &Syncer) fetch_augments(locale string, dst string) ! {
	dir := if locale == 'en_US' { 'default' } else { locale.to_lower() }
	body := (s.fetch)('${s.cdragon}/plugins/rcp-be-lol-game-data/global/${dir}/v1/cherry-augments.json')!.bytestr()
	parse_augments(body, 0)!
	os.mkdir_all(os.dir(dst))!
	tmp := '${dst}.${obs.random_u64()}.tmp'
	os.write_file(tmp, body)!
	os.rename(tmp, dst)!
}
