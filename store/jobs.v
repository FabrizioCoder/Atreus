module store

import sync
import time

// The job queue (#59, ADR-002): background work as rows in `jobs`, claimed with
// FOR UPDATE SKIP LOCKED so several workers never take the same job. A claim is a lease: a worker
// that dies mid-job stops renewing it, and once it runs out another worker takes the job again.
// Delivery is at least once; handlers make their effects idempotent (a unique key per effect),
// so a job that runs twice has its effect once. After `max_attempts` a job is a dead letter:
// finished, with its last error, kept for `retention_jobs_days`.

pub struct Job {
pub:
	id           i64
	kind         string
	payload      string // JSON
	key          string // idempotency key; '' when none
	attempts     int    // this run included
	max_attempts int
}

pub struct NewJob {
pub:
	kind    string @[required]
	payload string = '{}'
	// key makes the job unique: a second job with the same key is not added while the first is
	// kept (until retention removes it, `retention_jobs_days` after it finished).
	key          string
	run_at       time.Time // zero: now
	max_attempts int = 5
}

// DeadJob is a job that failed `max_attempts` times.
pub struct DeadJob {
pub:
	id         i64
	kind       string
	payload    string
	key        string
	attempts   int
	last_error string
	failed_at  time.Time
}

pub interface Jobs {
	// enqueue adds a job; false when its key is already taken.
mut:
	enqueue(j NewJob) !bool
	// claim leases the next due job of one of `kinds` to `worker`; false when none is due.
	claim(worker string, kinds []string, lease time.Duration) !(Job, bool)
	// extend renews the lease; false when the job is no longer this worker's.
	extend(id i64, worker string, lease time.Duration) !bool
	// complete finishes the job; false when the lease was lost to another worker.
	complete(id i64, worker string) !bool
	// fail gives the job back to run again after `retry_in`, or makes it a dead letter after its
	// last attempt. It returns whether it is dead.
	fail(id i64, worker string, reason string, retry_in time.Duration) !bool
	// dead lists the newest dead letters.
	dead(limit int) ![]DeadJob
	// pending counts jobs of `kind` not finished yet.
	pending(kind string) !int
}

// MemoryJobs is Jobs in memory, for tests; `now` can be moved to expire leases.
@[heap]
pub struct MemoryJobs {
mut:
	mu   &sync.Mutex = sync.new_mutex()
	rows []MemJob
	next i64 = 1
pub mut:
	now fn () time.Time = time.now
}

struct MemJob {
mut:
	job          Job
	run_at       time.Time
	locked_until time.Time
	locked_by    string
	last_error   string
	done_at      time.Time
	done         bool
}

pub fn new_memory_jobs() &MemoryJobs {
	return &MemoryJobs{}
}

pub fn (mut m MemoryJobs) enqueue(j NewJob) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if j.key != '' && m.rows.any(it.job.key == j.key) {
		return false
	}
	m.rows << MemJob{
		job:    Job{
			id:           m.next
			kind:         j.kind
			payload:      j.payload
			key:          j.key
			max_attempts: j.max_attempts
		}
		run_at: if j.run_at.unix() == 0 { m.now() } else { j.run_at }
	}
	m.next++
	return true
}

pub fn (mut m MemoryJobs) claim(worker string, kinds []string, lease time.Duration) !(Job, bool) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	now := m.now()
	// A job whose last lease ran out after its last attempt is dead.
	for mut r in m.rows {
		if !r.done && r.locked_by != '' && r.locked_until <= now
			&& r.job.attempts >= r.job.max_attempts {
			r.done = true
			r.done_at = now
			if r.last_error == '' {
				r.last_error = 'lease expired'
			}
		}
	}
	mut best := -1
	for i, r in m.rows {
		if r.done || r.job.kind !in kinds || r.run_at > now
			|| (r.locked_by != '' && r.locked_until > now) || r.job.attempts >= r.job.max_attempts {
			continue
		}
		if best < 0 || r.run_at < m.rows[best].run_at {
			best = i
		}
	}
	if best < 0 {
		return Job{}, false
	}
	m.rows[best].locked_by = worker
	m.rows[best].locked_until = now.add(lease)
	m.rows[best].job = Job{
		...m.rows[best].job
		attempts: m.rows[best].job.attempts + 1
	}
	return m.rows[best].job, true
}

fn (mut m MemoryJobs) mine(id i64, worker string) int {
	for i, r in m.rows {
		if r.job.id == id && r.locked_by == worker && !r.done {
			return i
		}
	}
	return -1
}

pub fn (mut m MemoryJobs) extend(id i64, worker string, lease time.Duration) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	i := m.mine(id, worker)
	if i < 0 {
		return false
	}
	m.rows[i].locked_until = m.now().add(lease)
	return true
}

pub fn (mut m MemoryJobs) complete(id i64, worker string) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	i := m.mine(id, worker)
	if i < 0 {
		return false
	}
	m.rows[i].done = true
	m.rows[i].done_at = m.now()
	m.rows[i].locked_by = ''
	m.rows[i].last_error = ''
	return true
}

pub fn (mut m MemoryJobs) fail(id i64, worker string, reason string, retry_in time.Duration) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	i := m.mine(id, worker)
	if i < 0 {
		return false
	}
	now := m.now()
	m.rows[i].locked_by = ''
	m.rows[i].last_error = reason
	m.rows[i].run_at = now.add(retry_in)
	if m.rows[i].job.attempts >= m.rows[i].job.max_attempts {
		m.rows[i].done = true
		m.rows[i].done_at = now
		return true
	}
	return false
}

pub fn (mut m MemoryJobs) dead(limit int) ![]DeadJob {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut out := m.rows.filter(it.done && it.last_error != '').map(DeadJob{
		id:         it.job.id
		kind:       it.job.kind
		payload:    it.job.payload
		key:        it.job.key
		attempts:   it.job.attempts
		last_error: it.last_error
		failed_at:  it.done_at
	})
	out.sort(a.failed_at > b.failed_at)
	return out#[..limit]
}

pub fn (mut m MemoryJobs) pending(kind string) !int {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.rows.filter(!it.done && it.job.kind == kind).len
}

// PgJobs is Jobs on PostgreSQL.
pub struct PgJobs {
mut:
	db &Pg
}

pub fn new_pg_jobs(db &Pg) &PgJobs {
	return &PgJobs{
		db: db
	}
}

pub fn (mut p PgJobs) enqueue(j NewJob) !bool {
	run_ms := if j.run_at.unix() == 0 { '0' } else { j.run_at.unix_milli().str() }
	rows := p.db.query("INSERT INTO jobs (kind, payload, idempotency_key, run_at, max_attempts) VALUES ($1, $2::jsonb, NULLIF($3, ''), CASE WHEN $4::bigint = 0 THEN now() ELSE to_timestamp($4::bigint / 1000.0) END, $5::int) ON CONFLICT (idempotency_key) DO NOTHING RETURNING 1",
		j.kind, j.payload, j.key, run_ms, j.max_attempts.str())!
	return rows.len > 0
}

pub fn (mut p PgJobs) claim(worker string, kinds []string, lease time.Duration) !(Job, bool) {
	p.db.exec("UPDATE jobs SET done_at = now(), last_error = coalesce(last_error, 'lease expired') WHERE done_at IS NULL AND locked_until < now() AND attempts >= max_attempts")!
	rows := p.db.query('UPDATE jobs SET locked_by = $1, locked_until = now() + make_interval(secs => $2::double precision / 1000), attempts = attempts + 1 WHERE id = (SELECT id FROM jobs WHERE done_at IS NULL AND run_at <= now() AND (locked_until IS NULL OR locked_until < now()) AND attempts < max_attempts AND kind = ANY($3::text[]) ORDER BY run_at, id LIMIT 1 FOR UPDATE SKIP LOCKED) RETURNING id, kind, payload::text, coalesce(idempotency_key, $4), attempts, max_attempts',
		worker, lease.milliseconds().str(), pg_text_array(kinds), '')!
	if rows.len == 0 {
		return Job{}, false
	}
	r := rows[0]
	return Job{
		id:           col(r, 0).i64()
		kind:         col(r, 1)
		payload:      col(r, 2)
		key:          col(r, 3)
		attempts:     col(r, 4).int()
		max_attempts: col(r, 5).int()
	}, true
}

pub fn (mut p PgJobs) extend(id i64, worker string, lease time.Duration) !bool {
	return p.db.query('UPDATE jobs SET locked_until = now() + make_interval(secs => $3::double precision / 1000) WHERE id = $1 AND locked_by = $2 AND done_at IS NULL RETURNING 1',
		id.str(), worker, lease.milliseconds().str())!.len > 0
}

pub fn (mut p PgJobs) complete(id i64, worker string) !bool {
	return p.db.query('UPDATE jobs SET done_at = now(), locked_by = NULL, locked_until = NULL, last_error = NULL WHERE id = $1 AND locked_by = $2 AND done_at IS NULL RETURNING 1',
		id.str(), worker)!.len > 0
}

pub fn (mut p PgJobs) fail(id i64, worker string, reason string, retry_in time.Duration) !bool {
	rows := p.db.query('UPDATE jobs SET locked_by = NULL, locked_until = NULL, last_error = $3, run_at = now() + make_interval(secs => $4::double precision / 1000), done_at = CASE WHEN attempts >= max_attempts THEN now() END WHERE id = $1 AND locked_by = $2 AND done_at IS NULL RETURNING done_at IS NOT NULL',
		id.str(), worker, reason, retry_in.milliseconds().str())!
	return rows.len > 0 && col(rows[0], 0) == 't'
}

pub fn (mut p PgJobs) dead(limit int) ![]DeadJob {
	rows := p.db.query('SELECT id, kind, payload::text, coalesce(idempotency_key, $2), attempts, last_error, extract(epoch FROM done_at)::bigint FROM jobs WHERE done_at IS NOT NULL AND last_error IS NOT NULL ORDER BY done_at DESC, id DESC LIMIT $1::int',
		limit.str(), '')!
	return rows.map(DeadJob{
		id:         col(it, 0).i64()
		kind:       col(it, 1)
		payload:    col(it, 2)
		key:        col(it, 3)
		attempts:   col(it, 4).int()
		last_error: col(it, 5)
		failed_at:  time.unix(col(it, 6).i64())
	})
}

pub fn (mut p PgJobs) pending(kind string) !int {
	rows := p.db.query('SELECT count(*) FROM jobs WHERE kind = $1 AND done_at IS NULL', kind)!
	return col(rows[0], 0).int()
}

// pg_text_array writes a PostgreSQL text[] literal, quoting every element.
fn pg_text_array(items []string) string {
	return '{' + items.map('"' + it.replace('\\', '\\\\').replace('"', '\\"') + '"').join(',') + '}'
}
