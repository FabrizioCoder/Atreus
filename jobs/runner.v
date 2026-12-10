module jobs

import json2
import obs
import store
import sync
import time

// Runner works the job queue (#59): it claims a due job of a kind it has a handler for, renews
// the lease while the handler runs, and completes or fails the job. A handler that returns an
// error is retried with backoff until the job's last attempt, then left as a dead letter.
// Handlers must be idempotent: the queue delivers at least once.

pub type Handler = fn (job store.Job) !

pub struct RunnerOptions {
pub:
	worker  string @[required] // this process, as `locked_by`
	lease   time.Duration = 2 * time.minute
	log     &obs.Logger   = obs.memory_logger()
	metrics &obs.Metrics  = obs.new_metrics()
	// backoff is how long a failed job waits before its next attempt.
	backoff fn (attempt int) time.Duration = default_backoff
}

// default_backoff doubles from 30 s up to an hour.
pub fn default_backoff(attempt int) time.Duration {
	mut d := 30 * time.second
	for _ in 1 .. attempt {
		d *= 2
		if d >= time.hour {
			return time.hour
		}
	}
	return d
}

@[heap]
pub struct Runner {
	RunnerOptions
mut:
	queue    store.Jobs
	handlers map[string]Handler
}

pub fn new_runner(queue store.Jobs, o RunnerOptions) &Runner {
	return &Runner{
		RunnerOptions: o
		queue:         queue
	}
}

// handle registers the handler of a kind of job.
pub fn (mut r Runner) handle(kind string, h Handler) {
	r.handlers[kind] = h
}

// run_once works one due job. It returns false when there was none.
pub fn (mut r Runner) run_once() !bool {
	kinds := r.handlers.keys()
	if kinds.len == 0 {
		return false
	}
	mut q := r.queue
	job, ok := q.claim(r.worker, kinds, r.lease)!
	if !ok {
		return false
	}
	h := r.handlers[job.kind] or { return error('jobs: no handler for ${job.kind}') }
	// The heartbeat renews the lease at a third of its length until the handler returns.
	done := chan bool{cap: 1}
	mut wg := sync.new_waitgroup()
	wg.add(1)
	spawn r.heartbeat(job.id, done, mut wg)
	start := time.now()
	h(job) or {
		done <- true
		wg.wait()
		dead := q.fail(job.id, r.worker, err.msg(), r.backoff(job.attempts))!
		r.metrics.inc('jobs_total', 'Background jobs run', {
			'kind':   job.kind
			'result': if dead { 'dead' } else { 'retry' }
		}, 1)
		fields := {
			'kind':     json2.Any(job.kind)
			'id':       json2.Any(job.id)
			'attempts': json2.Any(job.attempts)
			'error':    json2.Any(err.msg())
		}
		if dead {
			r.log.error('job dead', fields)
		} else {
			r.log.warn('job failed', fields)
		}
		return true
	}
	done <- true
	wg.wait()
	kept := q.complete(job.id, r.worker)!
	r.metrics.inc('jobs_total', 'Background jobs run', {
		'kind':   job.kind
		'result': if kept { 'done' } else { 'lease_lost' }
	}, 1)
	r.metrics.observe('job_seconds', 'Time a job takes', {
		'kind': job.kind
	}, time.since(start).seconds())
	if !kept {
		// Another worker took the job after this lease ran out; its idempotent effect is kept.
		r.log.warn('job lease lost', {
			'kind': json2.Any(job.kind)
			'id':   json2.Any(job.id)
		})
	}
	return true
}

fn (mut r Runner) heartbeat(id i64, done chan bool, mut wg sync.WaitGroup) {
	defer {
		wg.done()
	}
	mut q := r.queue
	for {
		select {
			_ := <-done {
				return
			}
			r.lease / 3 {
				if !(q.extend(id, r.worker, r.lease) or { true }) {
					return
				}
			}
		}
	}
}

// depth_every is how often keep_running publishes the queue depth.
const depth_every = 15 * time.second

// publish_depth sets jobs_pending, the jobs of each handled kind not finished yet (#62).
pub fn (mut r Runner) publish_depth() {
	mut q := r.queue
	for kind in r.handlers.keys() {
		n := q.pending(kind) or { continue }
		r.metrics.set('jobs_pending', 'Jobs not finished yet', {
			'kind': kind
		}, f64(n))
	}
}

// keep_running works jobs until `stop` closes, waiting `idle` when the queue is empty.
pub fn (mut r Runner) keep_running(idle time.Duration, stop chan bool) {
	mut published := time.Time{}
	for {
		if time.since(published) >= depth_every {
			r.publish_depth()
			published = time.now()
		}
		worked := r.run_once() or {
			r.log.error('job queue', obs.err_fields(err))
			false
		}
		if worked {
			select {
				_ := <-stop {
					return
				}
				else {
				}
			}
			continue
		}
		select {
			_ := <-stop {
				return
			}
			idle {
			}
		}
	}
}
