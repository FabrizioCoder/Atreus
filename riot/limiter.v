module riot

import obs
import store
import sync
import time

// Limit is one Riot rate limit: `count` requests per `window`.
pub struct Limit {
pub:
	count  int
	window time.Duration
}

pub fn (l Limit) str() string {
	return '${l.count}:${l.window / time.second}'
}

// parse_limits reads Riot's header format and our configuration format: '500:10,30000:600'
// (count:seconds). The configuration also accepts '500/10s,30000/10m'.
pub fn parse_limits(s string) ![]Limit {
	mut out := []Limit{}
	for part in s.split(',') {
		p := part.trim_space()
		if p == '' {
			continue
		}
		mut count := ''
		mut win := ''
		if p.contains(':') {
			count, win = p.split_once(':') or { '', '' }
			win += 's'
		} else {
			count, win = p.split_once('/') or { return error('rate limit `${p}`: want count/window') }
		}
		n := count.int()
		w := parse_window(win)!
		if n <= 0 || w <= 0 {
			return error('rate limit `${p}`: count and window must be positive')
		}
		out << Limit{n, w}
	}
	return out
}

fn parse_window(s string) !time.Duration {
	if s.len < 2 {
		return error('rate limit window `${s}`')
	}
	n := s[..s.len - 1].i64()
	return match s[s.len - 1] {
		`s` { n * time.second }
		`m` { n * time.minute }
		`h` { n * time.hour }
		else { error('rate limit window `${s}`: use s, m or h') }
	}
}

// Class is who a call is for (#60). Every class shares the same windows, but each may only fill
// them up to its ceiling: interactive commands up to the whole limit, tracking up to what the
// commands' reservation leaves, and the crawler only what both reservations leave. So background
// work never takes the slots commands need, and a busy tracker starves the crawler first.
pub enum Class {
	interactive
	tracking
	crawler
}

// Reserve is the share of every window kept for the classes above: `interactive` is kept from
// tracking and the crawler, `tracking` from the crawler.
pub struct Reserve {
pub:
	interactive f64 = 0.3
	tracking    f64 = 0.3
}

// ceiling is the share of a window `c` may fill.
pub fn (r Reserve) ceiling(c Class) f64 {
	return match c {
		.interactive { 1.0 }
		.tracking { 1.0 - r.interactive }
		.crawler { 1.0 - r.interactive - r.tracking }
	}
}

// capped is a limit as one class sees it; a class always gets at least one slot per window.
fn capped(l Limit, ceiling f64) Limit {
	n := int(f64(l.count) * ceiling + 1e-9) // 1 - 0.3 - 0.3 is 0.39999…
	return Limit{if n < 1 { 1 } else { n }, l.window}
}

// Limiter hands out request slots. Every call to Riot takes one first, for the application
// limits of its routing value and the limits of its method (#17), within its class' share (#60).
// Routing values are platforms (`la1`) and regions (`americas`): each has its own windows.
pub interface Limiter {
	// acquire_class takes a slot, or says how long to wait before trying again.
mut:
	acquire_class(region string, method string, class Class) !time.Duration
	// learn records the method limits Riot reports in X-Method-Rate-Limit.
	learn(region string, method string, limits []Limit) !
	// learn_app records the application limits Riot reports in X-App-Rate-Limit.
	learn_app(region string, limits []Limit) !
	// pause stops a region, or one method in it, after a 429.
	pause(region string, method string, d time.Duration) !
	// usage is how full the region's fullest application window is, 0..1 (the budget guard, #52).
	usage(region string) !f64
}

// take waits for an interactive slot, up to `max_wait`.
pub fn take(mut l Limiter, region string, method string, max_wait time.Duration) ! {
	take_class(mut l, region, method, .interactive, max_wait)!
}

// take_class waits for a slot of `class`, up to `max_wait`.
pub fn take_class(mut l Limiter, region string, method string, class Class, max_wait time.Duration) ! {
	deadline := time.now().add(max_wait)
	for {
		wait := l.acquire_class(region, method, class)!
		if wait <= 0 {
			return
		}
		if time.now().add(wait) > deadline {
			return RiotError{
				kind:        .rate_limited
				region:      region
				method:      method
				retry_after: wait
				detail:      'no slot within ${max_wait}'
			}
		}
		time.sleep(wait)
	}
}

// RedisLimiter keeps sliding windows in Redis, so every process shares the key's budget.
pub struct RedisLimiter {
pub:
	app     []Limit
	prefix  string = 'atreus:rl'
	reserve Reserve
mut:
	redis &store.RedisStore
	// Method limits learned from headers, cached here and stored in Redis for other processes.
	mu      &sync.RwMutex = sync.new_rwmutex()
	methods map[string][]Limit
	apps    map[string][]Limit // learned application limits per region
}

pub fn new_redis_limiter(mut redis store.RedisStore, app []Limit) &RedisLimiter {
	return &RedisLimiter{
		app:   app
		redis: redis
	}
}

// One sliding window per limit, as a sorted set of request times. The script checks every
// window and the pauses, and only takes the slot in all of them when all have room; it runs on
// Redis' clock, so processes on different machines agree. It returns {wait ms, now ms}.
const acquire_script = "
local t = redis.call('TIME')
local now = tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)
local n = #KEYS - 2
for i = n + 1, n + 2 do
	local p = redis.call('PTTL', KEYS[i])
	if p > 0 then return {p, now} end
end
local wait = 0
for i = 1, n do
	local count = tonumber(ARGV[2 * i])
	local win = tonumber(ARGV[2 * i + 1])
	redis.call('ZREMRANGEBYSCORE', KEYS[i], '-inf', now - win)
	if redis.call('ZCARD', KEYS[i]) >= count then
		local oldest = redis.call('ZRANGE', KEYS[i], 0, 0, 'WITHSCORES')
		local w = tonumber(oldest[2]) + win - now + 1
		if w > wait then wait = w end
	end
end
if wait > 0 then return {wait, now} end
for i = 1, n do
	redis.call('ZADD', KEYS[i], now, ARGV[1])
	redis.call('PEXPIRE', KEYS[i], tonumber(ARGV[2 * i + 1]))
end
return {0, now}
"

fn (l &RedisLimiter) method_limits(region string, method string) []Limit {
	l.mu.rlock()
	defer {
		l.mu.runlock()
	}
	return l.methods['${region}:${method}'] or { []Limit{} }
}

pub fn (mut l RedisLimiter) acquire(region string, method string) !time.Duration {
	wait, _ := l.acquire_at(region, method)!
	return wait
}

pub fn (mut l RedisLimiter) acquire_class(region string, method string, class Class) !time.Duration {
	wait, _ := l.acquire_class_at(region, method, class)!
	return wait
}

// acquire_at also returns Redis' time when the slot was taken, for the load test.
pub fn (mut l RedisLimiter) acquire_at(region string, method string) !(time.Duration, i64) {
	return l.acquire_class_at(region, method, .interactive)
}

// app_limits are the limits Riot reported for the region, or the configured ones.
fn (mut l RedisLimiter) app_limits(region string) []Limit {
	l.mu.rlock()
	learned := l.apps[region] or { []Limit{} }
	l.mu.runlock()
	if learned.len > 0 {
		return learned
	}
	got := l.redis.get('${l.prefix}:${region}:app:limits') or { return l.app }
	if got.found {
		if limits := parse_limits(got.value) {
			l.mu.lock()
			l.apps[region] = limits
			l.mu.unlock()
			return limits
		}
	}
	return l.app
}

pub fn (mut l RedisLimiter) acquire_class_at(region string, method string, class Class) !(time.Duration, i64) {
	ceiling := l.reserve.ceiling(class)
	mut keys := []string{}
	mut args := ['${time.now().unix_nano()}-${obs.random_u64()}']
	for i, full in l.app_limits(region) {
		lim := capped(full, ceiling)
		keys << '${l.prefix}:${region}:app:${i}'
		args << lim.count.str()
		args << lim.window.milliseconds().str()
	}
	mut methods := l.method_limits(region, method)
	if methods.len == 0 {
		methods = l.load_method(region, method)
	}
	for i, full in methods {
		lim := capped(full, ceiling)
		keys << '${l.prefix}:${region}:m:${method}:${i}'
		args << lim.count.str()
		args << lim.window.milliseconds().str()
	}
	keys << '${l.prefix}:${region}:pause'
	keys << '${l.prefix}:${region}:m:${method}:pause'
	res := store.value_list(l.redis.eval(acquire_script, keys, args)!)
	if res.len != 2 {
		return error('rate limiter: unexpected reply')
	}
	return time.Duration(store.value_int(res[0]) * time.millisecond), store.value_int(res[1])
}

fn (mut l RedisLimiter) load_method(region string, method string) []Limit {
	got := l.redis.get('${l.prefix}:${region}:m:${method}:limits') or { return [] }
	if !got.found {
		return []
	}
	limits := parse_limits(got.value) or { return [] }
	l.mu.lock()
	l.methods['${region}:${method}'] = limits
	l.mu.unlock()
	return limits
}

pub fn (mut l RedisLimiter) learn(region string, method string, limits []Limit) ! {
	if limits.len == 0 || l.method_limits(region, method).map(it.str()) == limits.map(it.str()) {
		return
	}
	l.mu.lock()
	l.methods['${region}:${method}'] = limits
	l.mu.unlock()
	l.redis.set('${l.prefix}:${region}:m:${method}:limits', limits.map(it.str()).join(','),
		time.hour)!
}

pub fn (mut l RedisLimiter) learn_app(region string, limits []Limit) ! {
	if limits.len == 0 || l.app_limits(region).map(it.str()) == limits.map(it.str()) {
		return
	}
	l.mu.lock()
	l.apps[region] = limits
	l.mu.unlock()
	l.redis.set('${l.prefix}:${region}:app:limits', limits.map(it.str()).join(','), time.hour)!
}

// usage counts the requests in each application window on Redis' clock.
const usage_script = "
local t = redis.call('TIME')
local now = tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)
local most = 0
for i = 1, #KEYS do
	local n = redis.call('ZCOUNT', KEYS[i], now - tonumber(ARGV[2 * i]), '+inf')
	local share = n * 1000 / tonumber(ARGV[2 * i - 1])
	if share > most then most = share end
end
return math.floor(most)
"

pub fn (mut l RedisLimiter) usage(region string) !f64 {
	mut keys := []string{}
	mut args := []string{}
	for i, lim in l.app_limits(region) {
		keys << '${l.prefix}:${region}:app:${i}'
		args << lim.count.str()
		args << lim.window.milliseconds().str()
	}
	if keys.len == 0 {
		return 0
	}
	return f64(store.value_int(l.redis.eval(usage_script, keys, args)!)) / 1000.0
}

pub fn (mut l RedisLimiter) pause(region string, method string, d time.Duration) ! {
	key := if method == '' {
		'${l.prefix}:${region}:pause'
	} else {
		'${l.prefix}:${region}:m:${method}:pause'
	}
	l.redis.cmd('SET', key, '1', 'PX', d.milliseconds().str())!
}

// MemoryLimiter is the same algorithm in one process, for tests and single-process setups.
pub struct MemoryLimiter {
pub:
	app     []Limit
	reserve Reserve
mut:
	mu      &sync.Mutex = sync.new_mutex()
	windows map[string][]i64 // key -> request times, ms
	methods map[string][]Limit
	apps    map[string][]Limit
	pauses  map[string]i64 // key -> until, ms
	now     fn () i64 = fn () i64 {
		return time.now().unix_milli()
	}
}

pub fn new_memory_limiter(app []Limit) &MemoryLimiter {
	return &MemoryLimiter{
		app: app
	}
}

pub fn (mut l MemoryLimiter) acquire(region string, method string) !time.Duration {
	return l.acquire_class(region, method, .interactive)
}

pub fn (mut l MemoryLimiter) acquire_class(region string, method string, class Class) !time.Duration {
	ceiling := l.reserve.ceiling(class)
	l.mu.lock()
	defer {
		l.mu.unlock()
	}
	now := l.now()
	for key in [region, '${region}:${method}'] {
		until := l.pauses[key] or { 0 }
		if until > now {
			return (until - now) * time.millisecond
		}
	}
	mut windows := []string{}
	mut limits := []Limit{}
	app := l.apps[region] or { l.app }
	for i, lim in app {
		windows << '${region}:app:${i}'
		limits << capped(lim, ceiling)
	}
	for i, lim in l.methods['${region}:${method}'] or { []Limit{} } {
		windows << '${region}:m:${method}:${i}'
		limits << capped(lim, ceiling)
	}
	mut wait := i64(0)
	for i, key in windows {
		win := limits[i].window.milliseconds()
		kept := (l.windows[key] or { []i64{} }).filter(it > now - win)
		l.windows[key] = kept
		if kept.len >= limits[i].count {
			w := kept[0] + win - now + 1
			if w > wait {
				wait = w
			}
		}
	}
	if wait > 0 {
		return wait * time.millisecond
	}
	for key in windows {
		l.windows[key] << now
	}
	return 0
}

pub fn (mut l MemoryLimiter) learn(region string, method string, limits []Limit) ! {
	l.mu.lock()
	l.methods['${region}:${method}'] = limits
	l.mu.unlock()
}

pub fn (mut l MemoryLimiter) learn_app(region string, limits []Limit) ! {
	if limits.len == 0 {
		return
	}
	l.mu.lock()
	l.apps[region] = limits
	l.mu.unlock()
}

pub fn (mut l MemoryLimiter) usage(region string) !f64 {
	l.mu.lock()
	defer {
		l.mu.unlock()
	}
	now := l.now()
	mut most := 0.0
	for i, lim in l.apps[region] or { l.app } {
		win := lim.window.milliseconds()
		n := (l.windows['${region}:app:${i}'] or { []i64{} }).filter(it > now - win).len
		share := f64(n) / f64(lim.count)
		if share > most {
			most = share
		}
	}
	return most
}

pub fn (mut l MemoryLimiter) pause(region string, method string, d time.Duration) ! {
	l.mu.lock()
	key := if method == '' { region } else { '${region}:${method}' }
	l.pauses[key] = l.now() + d.milliseconds()
	l.mu.unlock()
}
