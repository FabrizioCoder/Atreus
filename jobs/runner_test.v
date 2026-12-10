module jobs

import store
import sync
import time

@[heap]
struct Clock {
mut:
	t time.Time = time.unix(1_800_000_000)
}

// Effects is an idempotent side effect: a key is written once, however often a job runs.
@[heap]
struct Effects {
mut:
	mu   &sync.Mutex = sync.new_mutex()
	keys map[string]int
}

fn (mut e Effects) apply(key string) {
	e.mu.lock()
	if key !in e.keys {
		e.keys[key] = 1
	}
	e.mu.unlock()
}

fn setup(mut clock Clock) (&store.MemoryJobs, &Effects) {
	mut q := store.new_memory_jobs()
	q.now = fn [clock] () time.Time {
		return clock.t
	}
	return q, &Effects{}
}

// #59: a worker killed mid-job, after or before its effect, never loses nor duplicates it.
fn test_a_killed_worker_neither_loses_nor_duplicates() ! {
	mut clock := &Clock{}
	mut q, mut effects := setup(mut clock)
	mut r := new_runner(q, worker: 'b', lease: time.minute)
	r.handle('post', fn [mut effects] (job store.Job) ! {
		effects.apply(job.key)
	})
	// Worker A takes "post-1", applies the effect and dies before completing it.
	q.enqueue(kind: 'post', key: 'post-1')!
	a1, _ := q.claim('a', ['post'], time.minute)!
	effects.apply(a1.key)
	// Worker A takes "post-2" and dies before the effect.
	q.enqueue(kind: 'post', key: 'post-2')!
	q.claim('a', ['post'], time.minute)!
	assert !r.run_once()!, 'both are still leased to A'
	clock.t = clock.t.add(2 * time.minute)
	assert r.run_once()!
	assert r.run_once()!
	assert !r.run_once()!
	assert effects.keys == {
		'post-1': 1
		'post-2': 1
	}
	assert q.pending('post')! == 0
	assert !q.complete(a1.id, 'a')!, 'A comes back too late: B finished it'
}

// A failing handler is retried with backoff, then the job is a dead letter.
fn test_failures_back_off_then_die() ! {
	mut clock := &Clock{}
	mut q, _ := setup(mut clock)
	mut r := new_runner(q, worker: 'w')
	mut calls := &Effects{}
	r.handle('flaky', fn [mut calls] (job store.Job) ! {
		calls.apply('attempt-${job.attempts}')
		return error('riot is down')
	})
	q.enqueue(kind: 'flaky', max_attempts: 3)!
	assert r.run_once()!
	assert !r.run_once()!, 'waits for its backoff'
	clock.t = clock.t.add(default_backoff(1))
	assert r.run_once()!
	clock.t = clock.t.add(default_backoff(2))
	assert r.run_once()!
	clock.t = clock.t.add(time.hour)
	assert !r.run_once()!, 'dead after 3 attempts'
	assert calls.keys.len == 3
	dead := q.dead(5)!
	assert dead.len == 1 && dead[0].last_error == 'riot is down' && dead[0].attempts == 3
	assert default_backoff(1) == 30 * time.second && default_backoff(2) == time.minute
	assert default_backoff(20) == time.hour
}

// The heartbeat keeps a long job leased: nobody else takes it while it runs.
fn test_heartbeat_keeps_the_lease() ! {
	mut q := store.new_memory_jobs()
	mut r := new_runner(q, worker: 'slow', lease: 90 * time.millisecond)
	mut seen := &Effects{}
	r.handle('long', fn [mut q, mut seen] (job store.Job) ! {
		for i in 0 .. 4 {
			time.sleep(80 * time.millisecond)
			_, stolen := q.claim('thief', ['long'], time.minute)!
			if stolen {
				seen.apply('stolen-${i}')
			}
		}
	})
	q.enqueue(kind: 'long')!
	assert r.run_once()!
	assert seen.keys.len == 0, 'the lease was renewed while the job ran'
	assert q.pending('long')! == 0
}

// keep_running drains the queue and stops when asked.
fn test_keep_running_stops() ! {
	mut q := store.new_memory_jobs()
	mut r := new_runner(q, worker: 'w')
	mut done := &Effects{}
	r.handle('x', fn [mut done] (job store.Job) ! {
		done.apply(job.key)
	})
	for i in 0 .. 3 {
		q.enqueue(kind: 'x', key: 'x-${i}')!
	}
	stop := chan bool{}
	spawn fn [mut r, stop] () {
		r.keep_running(10 * time.millisecond, stop)
	}()
	deadline := time.now().add(2 * time.second)
	for q.pending('x')! > 0 && time.now() < deadline {
		time.sleep(10 * time.millisecond)
	}
	stop.close()
	assert done.keys.len == 3
}
