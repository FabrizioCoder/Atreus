module riot

import store
import time

// Breaker stops calling a region that keeps failing (#19). It lives in the shared store: when
// one process sees LAN down, every process stops hammering it.
//
// Closed: calls go through and failures count in a window. After `threshold` failures within
// `window` it opens for `cooldown`: calls fail at once with `unavailable` and the time left.
// Then it is half-open for another cooldown: calls go through, the first success closes it and
// the first failure opens it again.
pub struct Breaker {
pub:
	threshold int           = 8
	window    time.Duration = 30 * time.second
	cooldown  time.Duration = 30 * time.second
	prefix    string        = 'atreus:riot:breaker'
pub mut:
	kv store.Kv = store.new_memory_kv() // the client sets its shared store
}

pub enum BreakerState {
	closed
	open
	half_open
}

// state reads the region's breaker: one GET. When open, it also says for how long.
pub fn (mut b Breaker) state(region string) (BreakerState, time.Duration) {
	// The value is when the open state ends; the key lives a cooldown longer (half-open).
	got := b.kv.get('${b.prefix}:${region}') or { return BreakerState.closed, time.Duration(0) }
	if !got.found {
		return .closed, 0
	}
	left := got.value.i64() - time.now().unix_milli()
	if left > 0 {
		return .open, left * time.millisecond
	}
	return .half_open, 0
}

// failure records a failed call; `was` is the state the call saw before it ran.
pub fn (mut b Breaker) failure(region string, was BreakerState) {
	if was == .half_open {
		b.open(region)
		return
	}
	n := b.kv.incr('${b.prefix}:${region}:fails', 1, b.window) or { return }
	if n >= b.threshold {
		b.open(region)
	}
}

fn (mut b Breaker) open(region string) {
	until := time.now().unix_milli() + b.cooldown.milliseconds()
	b.kv.set('${b.prefix}:${region}', until.str(), 2 * b.cooldown) or {}
	b.kv.del('${b.prefix}:${region}:fails') or {}
}

// success closes a half-open breaker.
pub fn (mut b Breaker) success(region string, was BreakerState) {
	if was == .half_open {
		b.kv.del('${b.prefix}:${region}') or {}
	}
}
