module obs

import rand
import sync

// V's default random generator is not safe to call from several threads at once (the race
// detector caught it in the rate limiter). Every random number Atreus needs goes through here.
const random_mu = sync.new_mutex()

// random_u64 is a random number, safe from any thread.
pub fn random_u64() u64 {
	random_mu.lock()
	defer {
		random_mu.unlock()
	}
	return rand.u64()
}

// random_between is a random number in [lo, hi), safe from any thread.
pub fn random_between(lo i64, hi i64) i64 {
	if hi <= lo {
		return lo
	}
	random_mu.lock()
	defer {
		random_mu.unlock()
	}
	return rand.i64_in_range(lo, hi) or { lo }
}
