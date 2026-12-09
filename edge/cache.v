module edge

import obs
import store
import time
import veyfert.cache

// RedisCacheAdapter is the second level of veyfert's typed cache, shared by every bot process
// (#14). veyfert writes each resource as JSON under keys such as `guild:30` or `role:30:50`; they
// live in Redis under `prefix`, with a TTL refreshed on every write so the cache stays bounded.
@[heap]
pub struct RedisCacheAdapter {
pub:
	prefix string        = 'atreus:dc:'
	ttl    time.Duration = 7 * 24 * time.hour
mut:
	r   &store.RedisStore
	log &obs.Logger
}

pub fn new_redis_cache_adapter(r &store.RedisStore, log &obs.Logger) &RedisCacheAdapter {
	return &RedisCacheAdapter{
		r:   r
		log: log
	}
}

// cache_options keeps only what features need: guilds, channels and roles (feed channels and
// rank roles), so memory stays bounded; see docs/cache.md.
pub fn cache_options(adapter ?cache.Adapter) cache.Options {
	return cache.Options{
		guilds:          true
		channels:        true
		roles:           true
		users:           false
		members:         false
		emojis:          false
		stickers:        false
		presences:       false
		voice_states:    false
		stage_instances: false
		bans:            false
		messages:        0
		adapter:         adapter
	}
}

pub fn (mut a RedisCacheAdapter) get(key string) ?string {
	got := a.r.get(a.prefix + key) or {
		a.fail('get', err)
		return none
	}
	if !got.found {
		return none
	}
	return got.value
}

pub fn (mut a RedisCacheAdapter) set(key string, value string) {
	a.r.set(a.prefix + key, value, a.ttl) or { a.fail('set', err) }
}

pub fn (mut a RedisCacheAdapter) remove(key string) {
	a.r.del(a.prefix + key) or { a.fail('remove', err) }
}

pub fn (mut a RedisCacheAdapter) scan(prefix string) []string {
	keys := a.scan_full(a.prefix + prefix) or {
		a.fail('scan', err)
		return []
	}
	return keys.map(it[a.prefix.len..])
}

pub fn (mut a RedisCacheAdapter) flush() {
	keys := a.scan_full(a.prefix) or {
		a.fail('flush', err)
		return
	}
	for i := 0; i < keys.len; i += 500 {
		mut args := ['UNLINK']
		args << keys[i..if i + 500 < keys.len { i + 500 } else { keys.len }]
		a.r.cmd(...args) or { a.fail('flush', err) }
	}
}

fn (mut a RedisCacheAdapter) scan_full(prefix string) ![]string {
	pattern := glob_escape(prefix) + '*'
	mut cursor := '0'
	mut out := []string{}
	for {
		reply := store.value_list(a.r.cmd('SCAN', cursor, 'MATCH', pattern, 'COUNT', '1000')!)
		if reply.len != 2 {
			return error('unexpected SCAN reply')
		}
		cursor = store.value_str(reply[0])
		for k in store.value_list(reply[1]) {
			out << store.value_str(k)
		}
		if cursor == '0' {
			break
		}
	}
	return out
}

fn (mut a RedisCacheAdapter) fail(op string, err IError) {
	a.log.warn('discord cache ${op} failed', obs.err_fields(err))
}

// glob_escape escapes Redis glob characters so a key prefix matches only itself.
fn glob_escape(s string) string {
	mut out := []u8{cap: s.len}
	for c in s {
		if c in [`*`, `?`, `[`, `]`, `\\`] {
			out << `\\`
		}
		out << c
	}
	return out.bytestr()
}
