// Package store: storage interfaces (ADR-002), their PostgreSQL and Redis implementations,
// migrations and in-memory fakes for tests.
module store

import sync
import time

// Got is the answer of Kv.get: the value and whether the key existed.
pub struct Got {
pub:
	value string
	found bool
}

// Kv is shared, best-effort key-value storage with expiry (Redis in production). Values may
// vanish at any time; callers must treat a miss as "ask the source again".
pub interface Kv {
mut:
	get(key string) !Got
	// set stores `value`; ttl 0 keeps it until deleted (use sparingly: ADR-002 wants a TTL).
	set(key string, value string, ttl time.Duration) !
	// set_nx stores `value` only when the key is absent and reports whether it did.
	set_nx(key string, value string, ttl time.Duration) !bool
	del(key string) !
	// incr adds `by` and returns the new value; the TTL is set when the key is created.
	incr(key string, by i64, ttl time.Duration) !i64
}

// MemoryKv is the in-process Kv for tests and single-process development.
@[heap]
pub struct MemoryKv {
mut:
	mu      &sync.Mutex = sync.new_mutex()
	values  map[string]string
	expires map[string]i64 // unix milliseconds; absent = never
	now     fn () i64 = fn () i64 {
		return time.now().unix_milli()
	}
}

pub fn new_memory_kv() &MemoryKv {
	return &MemoryKv{}
}

// with_clock makes the store use `now` (unix milliseconds) instead of the wall clock.
pub fn (mut m MemoryKv) with_clock(now fn () i64) {
	m.now = now
}

fn (mut m MemoryKv) live(key string) bool {
	if exp := m.expires[key] {
		if m.now() >= exp {
			m.values.delete(key)
			m.expires.delete(key)
			return false
		}
	}
	return key in m.values
}

pub fn (mut m MemoryKv) get(key string) !Got {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if !m.live(key) {
		return Got{}
	}
	return Got{
		value: m.values[key]
		found: true
	}
}

pub fn (mut m MemoryKv) set(key string, value string, ttl time.Duration) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.put(key, value, ttl)
}

fn (mut m MemoryKv) put(key string, value string, ttl time.Duration) {
	m.values[key] = value
	if ttl > 0 {
		m.expires[key] = m.now() + ttl.milliseconds()
	} else {
		m.expires.delete(key)
	}
}

pub fn (mut m MemoryKv) set_nx(key string, value string, ttl time.Duration) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if m.live(key) {
		return false
	}
	m.put(key, value, ttl)
	return true
}

pub fn (mut m MemoryKv) del(key string) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.values.delete(key)
	m.expires.delete(key)
}

pub fn (mut m MemoryKv) incr(key string, by i64, ttl time.Duration) !i64 {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if !m.live(key) {
		m.put(key, by.str(), ttl)
		return by
	}
	n := m.values[key].i64() + by
	m.values[key] = n.str()
	return n
}
