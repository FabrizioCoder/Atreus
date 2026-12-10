module riot

import os
import store
import sync
import time

fn test_parse_limits() ! {
	l := parse_limits('500:10,30000:600')!
	assert l.len == 2 && l[0].count == 500 && l[1].window == 10 * time.minute
	c := parse_limits('500/10s, 30000/10m')!
	assert c[1].window == 10 * time.minute
	parse_limits('500') or { return }
	assert false, 'a limit needs a window'
}

fn test_memory_limiter_holds_every_window() ! {
	mut now := &Clock{}
	mut l := new_memory_limiter([Limit{3, time.second}, Limit{5, 10 * time.second}])
	l.now = fn [now] () i64 {
		return now.t
	}
	for _ in 0 .. 3 {
		assert l.acquire('la1', 'm')! == 0
	}
	assert l.acquire('la1', 'm')! > 0, 'fourth in a second waits'
	assert l.acquire('la2', 'm')! == 0, 'another region has its own budget'
	now.t = 1001
	assert l.acquire('la1', 'm')! == 0
	assert l.acquire('la1', 'm')! == 0
	now.t = 2002
	w := l.acquire('la1', 'm')!
	assert w > 7 * time.second, 'the 10 s window is full: ${w}'
	l.learn('la1', 'x', [Limit{1, time.second}])!
	now.t = 20000
	assert l.acquire('la1', 'x')! == 0
	assert l.acquire('la1', 'x')! > 0, 'method limit'
}

// Several processes share one budget: four limiters on their own Redis connections hammer the
// same region, and no sliding window ever holds more than its limit (#17).
fn test_redis_limiter_across_processes() ! {
	url := os.getenv('ATREUS_TEST_REDIS_URL')
	if url == '' {
		eprintln('skipped: ATREUS_TEST_REDIS_URL is not set')
		return
	}
	limits := [Limit{10, time.second}, Limit{25, 3 * time.second}]
	region := 'test-${os.getpid()}'
	mut grants := &[]i64{}
	mut mu := sync.new_mutex()
	mut wg := sync.new_waitgroup()
	for _ in 0 .. 4 {
		wg.add(1)
		spawn fn [url, limits, region, mut grants, mut mu, mut wg] () {
			mut redis := store.connect_redis(url, 1) or { panic(err) }
			mut l := new_redis_limiter(mut redis, limits)
			deadline := time.now().add(4 * time.second)
			for time.now() < deadline {
				wait, at := l.acquire_at(region, 'm') or { panic(err) }
				if wait > 0 {
					time.sleep(if wait > 50 * time.millisecond {
						50 * time.millisecond
					} else {
						wait
					})
					continue
				}
				mu.lock()
				grants << at
				mu.unlock()
			}
			redis.close()
			wg.done()
		}()
	}
	wg.wait()
	mut g := grants.clone()
	g.sort()
	assert g.len >= 25, 'the limiter let requests through: ${g.len}'
	for lim in limits {
		win := lim.window.milliseconds()
		for i, t in g {
			mut n := 0
			for j in i .. g.len {
				if g[j] - t >= win {
					break
				}
				n++
			}
			assert n <= lim.count, '${n} requests within ${lim.window} (limit ${lim.count})'
		}
	}
}

@[heap]
struct Clock {
mut:
	t i64
}

// Classes share the windows (#60): tracking stops at 70% of a window, the crawler at 40%, and
// commands may always use the rest.
fn test_classes_share_the_window_with_reservations() ! {
	mut now := &Clock{}
	mut l := new_memory_limiter([Limit{10, time.second}])
	l.now = fn [now] () i64 {
		return now.t
	}
	mut tracked := 0
	for _ in 0 .. 20 {
		if l.acquire_class('americas', 'm', .tracking)! == 0 {
			tracked++
		}
	}
	assert tracked == 7, 'tracking fills its share only: ${tracked}'
	assert l.acquire_class('americas', 'm', .crawler)! > 0, 'saturated by tracking: no crawler calls'
	for _ in 0 .. 3 {
		assert l.acquire_class('americas', 'm', .interactive)! == 0, 'commands keep their reservation'
	}
	assert l.acquire_class('americas', 'm', .interactive)! > 0, 'and the whole limit holds'
	assert l.usage('americas')! == 1.0
	assert l.usage('la1')! == 0.0, 'another routing value has its own budget'
	// The crawler alone gets 40%.
	now.t = 5000
	mut crawled := 0
	for _ in 0 .. 10 {
		if l.acquire_class('americas', 'm', .crawler)! == 0 {
			crawled++
		}
	}
	assert crawled == 4
	assert l.usage('americas')! == 0.4
}

// Limits learned from X-App-Rate-Limit replace the configured ones, per routing value, and
// method limits apply within the class share too.
fn test_learned_limits_and_classes() ! {
	mut now := &Clock{}
	mut l := new_memory_limiter([Limit{100, time.second}])
	l.now = fn [now] () i64 {
		return now.t
	}
	l.learn_app('kr', [Limit{2, time.second}])!
	assert l.acquire('kr', 'm')! == 0
	assert l.acquire('kr', 'm')! == 0
	assert l.acquire('kr', 'm')! > 0, 'the learned app limit holds'
	assert l.acquire('euw1', 'm')! == 0, 'other routing values keep the configured limit'
	l.learn('euw1', 'slow', [Limit{10, time.second}])!
	mut n := 0
	for _ in 0 .. 10 {
		if l.acquire_class('euw1', 'slow', .crawler)! == 0 {
			n++
		}
	}
	assert n == 4, 'the crawler gets 40% of the method limit: ${n}'
	assert capped(Limit{1, time.second}, 0.4).count == 1, 'never less than one slot'
}

// The same classes, learned limits and usage on Redis, shared by every process.
fn test_redis_limiter_classes() ! {
	url := os.getenv('ATREUS_TEST_REDIS_URL')
	if url == '' {
		eprintln('skipped: ATREUS_TEST_REDIS_URL is not set')
		return
	}
	region := 'classes-${os.getpid()}'
	mut redis := store.connect_redis(url, 1)!
	mut l := new_redis_limiter(mut redis, [Limit{10, 5 * time.second}])
	mut tracked := 0
	for _ in 0 .. 12 {
		if l.acquire_class(region, 'm', .tracking)! == 0 {
			tracked++
		}
	}
	assert tracked == 7
	assert l.acquire_class(region, 'm', .crawler)! > 0
	assert l.acquire_class(region, 'm', .interactive)! == 0
	assert l.usage(region)! == 0.8
	// Another process sees the limits this one learned.
	l.learn_app(region + 'x', [Limit{1, 5 * time.second}])!
	mut other_conn := store.connect_redis(url, 1)!
	mut other := new_redis_limiter(mut other_conn, [Limit{10, 5 * time.second}])
	assert other.acquire(region + 'x', 'm')! == 0
	assert other.acquire(region + 'x', 'm')! > 0, 'learned app limit shared through Redis'
}

// Load test (#60): four background threads keep tracking and the crawler asking for slots as
// fast as they can, for two seconds. Commands, a few per second, get every slot at once, and the
// crawler gets nothing while tracking holds its share.
fn test_interactive_latency_under_background_load() ! {
	mut l := new_memory_limiter([Limit{20, time.second}])
	region := 'americas'
	stop := time.now().add(2 * time.second)
	mut counts := &Tally{}
	mut mu := sync.new_mutex()
	mut wg := sync.new_waitgroup()
	for i in 0 .. 4 {
		wg.add(1)
		class := if i % 2 == 0 { Class.tracking } else { Class.crawler }
		spawn fn [mut l, region, stop, class, mut counts, mut mu, mut wg] () {
			for time.now() < stop {
				if l.acquire_class(region, 'm', class) or { panic(err) } == 0 {
					mu.lock()
					if class == .tracking {
						counts.tracking++
					} else {
						counts.crawler++
					}
					mu.unlock()
				}
				time.sleep(time.millisecond)
			}
			wg.done()
		}()
	}
	mut worst := time.Duration(0)
	mut served := 0
	for time.now().add(300 * time.millisecond) < stop {
		start := time.now()
		take(mut l, region, 'm', time.second)!
		took := time.since(start)
		if took > worst {
			worst = took
		}
		served++
		time.sleep(250 * time.millisecond)
	}
	wg.wait()
	assert served >= 6
	assert worst < 20 * time.millisecond, 'commands never wait for background work: ${worst}'
	assert counts.tracking >= 14 && counts.tracking <= 3 * 14, 'tracking kept to its share: ${counts.tracking}'
	// The crawler only gets slots when a burst of old slots expires at once, never past its 40%.
	assert counts.crawler <= 2 * 8, 'the crawler only got what tracking left: ${counts.crawler}'
}

struct Tally {
mut:
	tracking int
	crawler  int
}
