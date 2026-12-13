module staticdata

import os
import sync

// Store is the synced data on disk:
//
//   <dir>/current                     the patch in use, such as 16.24.1
//   <dir>/<patch>/<locale>/*.json      champion, item, runesReforged, summoner, championFull
//   <dir>/<patch>/queues.json
//   <dir>/<patch>/img/{champion,item,spell,passive}/*.png, img/perk-images/…
//   <dir>/splash/<Champion>_<skin>.jpg  splash art as downloaded (not versioned by Riot)
//   <dir>/emblems/<tier>.png           rank emblems, cropped to the emblem, 600 px square
//   <dir>/profileicon/<id>.png
//   <dir>/augments/<locale>.json       Arena augments, and their icons next to it
//
// Readers only touch disk: nothing here goes to the network.
@[heap]
pub struct Store {
pub:
	dir string
mut:
	mu             &sync.RwMutex = sync.new_rwmutex()
	cache          map[string]&Data     // '<patch>/<locale>'
	details_cache  map[string]&Details  // '<patch>/<locale>', read on first use
	augments_cache map[string]&Augments // by locale
}

pub fn new_store(dir string) &Store {
	return &Store{
		dir: dir
	}
}

// current is the patch in use; none before the first sync.
pub fn (s &Store) current() ?string {
	v := os.read_file(os.join_path(s.dir, 'current')) or { return none }
	t := v.trim_space()
	return if t == '' { none } else { t }
}

// patches lists the patches on disk, newest first.
pub fn (s &Store) patches() []string {
	mut out := (os.ls(s.dir) or { [] }).filter(it[0].is_digit() && !it.ends_with('.tmp')
		&& os.is_dir(os.join_path(s.dir, it)))
	out.sort_with_compare(fn (a &string, b &string) int {
		return compare_versions(*b, *a)
	})
	return out
}

// compare_versions orders '16.9.1' before '16.10.1'.
pub fn compare_versions(a string, b string) int {
	pa := a.split('.').map(it.int())
	pb := b.split('.').map(it.int())
	for i in 0 .. if pa.len > pb.len { pa.len } else { pb.len } {
		x := if i < pa.len { pa[i] } else { 0 }
		y := if i < pb.len { pb[i] } else { 0 }
		if x != y {
			return if x < y { -1 } else { 1 }
		}
	}
	return 0
}

// data loads a patch's data in a locale (the current patch when `patch` is empty), once.
pub fn (mut s Store) data(patch string, locale string) !&Data {
	p := if patch != '' {
		patch
	} else {
		s.current() or { return error('static data: not synced yet') }
	}
	key := '${p}/${locale}'
	s.mu.rlock()
	if d := s.cache[key] {
		s.mu.runlock()
		return d
	}
	s.mu.runlock()
	dir := os.join_path(s.dir, p, locale)
	d := &Data{
		...parse(p, locale, os.read_file(os.join_path(dir, 'champion.json'))!, os.read_file(os.join_path(dir,
			'item.json'))!, os.read_file(os.join_path(dir, 'runesReforged.json'))!, os.read_file(os.join_path(dir,
			'summoner.json'))!, os.read_file(os.join_path(s.dir, p, 'queues.json')) or { '[]' })!
	}
	s.mu.lock()
	s.cache[key] = d
	s.mu.unlock()
	return d
}

// Paths of images, for the cards. They exist after a sync; check with os.exists when a card can
// do without one.
pub fn (s &Store) champion_square(patch string, c Champion) string {
	return os.join_path(s.dir, patch, 'img', 'champion', c.image.full)
}

pub fn (s &Store) item_icon(patch string, id int) string {
	return os.join_path(s.dir, patch, 'img', 'item', '${id}.png')
}

pub fn (s &Store) spell_icon(patch string, sp Spell) string {
	return os.join_path(s.dir, patch, 'img', 'spell', sp.image.full)
}

pub fn (s &Store) rune_icon(patch string, icon string) string {
	return os.join_path(s.dir, patch, 'img', icon)
}

pub fn (s &Store) splash(c Champion, skin int) string {
	return os.join_path(s.dir, 'splash', '${c.id}_${skin}.jpg')
}

pub fn (s &Store) emblem(tier string) string {
	return os.join_path(s.dir, 'emblems', '${tier.to_lower()}.png')
}

pub fn (s &Store) profile_icon(id int) string {
	return os.join_path(s.dir, 'profileicon', '${id}.png')
}
