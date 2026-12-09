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
