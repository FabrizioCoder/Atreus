module render

import crypto.sha256
import obs
import store
import time

// Key names one rendered page. Rendering again with the same key gives the same image, so it is
// cached: `version` changes when the data behind the card does (a new match, a new patch).
pub struct Key {
pub:
	command string // 'profile'
	args    string // the command's arguments, normalized: 'sombra arcana#lan|la1'
	page    int
	version string // of the data: match id, last update time, patch
	locale  string
}

// card_layout is part of every key: raise it when a cached card is drawn differently, so the
// images of the old drawing are not served.
const card_layout = 2

fn (k Key) redis_key() string {
	// The arguments are hashed: keys stay short and hold no user text.
	h := sha256.hexhash(k.args)[..16]
	return 'atreus:render:${card_layout}:${k.command}:${h}:${k.page}:${k.version}:${k.locale}'
}

// Cache keeps rendered pages in the shared store, so paging back and forth, the refresh button
// and every process reuse them.
@[heap]
pub struct Cache {
pub:
	ttl time.Duration = 15 * time.minute
pub mut:
	kv      store.Kv
	metrics &obs.Metrics
}

// get_or_render returns the cached image for `key`, or renders it with `build` and stores it.
// A store failure is not the user's problem: it renders and moves on.
pub fn (mut c Cache) get_or_render(key Key, build fn () !Image) !Image {
	k := key.redis_key()
	labels := {
		'command': key.command
	}
	if got := c.kv.get(k) {
		if got.found {
			c.metrics.inc('render_cache_total', 'Render cache lookups', {
				'command': key.command
				'result':  'hit'
			}, 1)
			data := got.value.bytes()
			w, h := png_size(data)
			return Image{
				png:    data
				width:  w
				height: h
			}
		}
	}
	c.metrics.inc('render_cache_total', 'Render cache lookups', {
		'command': key.command
		'result':  'miss'
	}, 1)
	img := build()!
	c.metrics.observe('render_seconds', 'Time to render one card to PNG', labels, img.elapsed.seconds())
	c.kv.set(k, img.png.bytestr(), c.ttl) or {}
	return img
}
