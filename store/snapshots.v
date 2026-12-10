module store

import sync
import time

// LpSnapshot is a player's ranked standing at one moment. Riot keeps no LP history, so Atreus
// records it (#49) and the /profile graph reads it back (#29).
pub struct LpSnapshot {
pub:
	puuid    string
	queue    string // RANKED_SOLO_5x5, RANKED_FLEX_SR
	taken_at time.Time
	tier     string // EMERALD
	division string // II; 'I' for apex tiers
	lp       int
	wins     int
	losses   int
}

// Snapshots keeps LpSnapshot. record skips a snapshot equal to the last one of the account and
// queue; history lists a queue's snapshots since a time, oldest first; latest_before is the
// last one taken before a time (the standing before a game, however often the game is handled).
pub interface Snapshots {
mut:
	record(s LpSnapshot) !bool
	history(puuid string, queue string, since time.Time) ![]LpSnapshot
	latest_before(puuid string, queue string, t time.Time) !(LpSnapshot, bool)
}

fn same_standing(a LpSnapshot, b LpSnapshot) bool {
	return a.tier == b.tier && a.division == b.division && a.lp == b.lp && a.wins == b.wins
		&& a.losses == b.losses
}

// MemorySnapshots is Snapshots in memory, for tests and local runs.
pub struct MemorySnapshots {
mut:
	mu  &sync.Mutex = sync.new_mutex()
	all []LpSnapshot
}

pub fn new_memory_snapshots() &MemorySnapshots {
	return &MemorySnapshots{}
}

pub fn (mut m MemorySnapshots) record(s LpSnapshot) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	for i := m.all.len - 1; i >= 0; i-- {
		prev := m.all[i]
		if prev.puuid == s.puuid && prev.queue == s.queue {
			if same_standing(prev, s) {
				return false
			}
			break
		}
	}
	m.all << s
	return true
}

pub fn (mut m MemorySnapshots) history(puuid string, queue string, since time.Time) ![]LpSnapshot {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut out := m.all.filter(it.puuid == puuid && it.queue == queue && it.taken_at >= since)
	out.sort(a.taken_at < b.taken_at)
	return out
}

pub fn (mut m MemorySnapshots) latest_before(puuid string, queue string, t time.Time) !(LpSnapshot, bool) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut best := LpSnapshot{}
	mut found := false
	for s in m.all {
		if s.puuid == puuid && s.queue == queue && s.taken_at < t
			&& (!found || s.taken_at >= best.taken_at) {
			best = s
			found = true
		}
	}
	return best, found
}

// PgSnapshots is Snapshots on PostgreSQL.
pub struct PgSnapshots {
mut:
	db &Pg
}

pub fn new_pg_snapshots(db &Pg) &PgSnapshots {
	return &PgSnapshots{
		db: db
	}
}

pub fn (mut p PgSnapshots) record(s LpSnapshot) !bool {
	last := p.db.query('SELECT tier, division, lp, wins, losses FROM lp_snapshots WHERE puuid = $1 AND queue = $2 ORDER BY taken_at DESC LIMIT 1',
		s.puuid, s.queue)!
	if last.len == 1 && same_standing(LpSnapshot{
		tier:     col(last[0], 0)
		division: col(last[0], 1)
		lp:       col(last[0], 2).int()
		wins:     col(last[0], 3).int()
		losses:   col(last[0], 4).int()
	}, s) {
		return false
	}
	p.db.exec('INSERT INTO lp_snapshots (puuid, queue, taken_at, tier, division, lp, wins, losses) VALUES ($1, $2, to_timestamp($3), $4, $5, $6, $7, $8) ON CONFLICT DO NOTHING',
		s.puuid, s.queue, epoch(s.taken_at), s.tier, s.division, s.lp.str(), s.wins.str(),
		s.losses.str())!
	return true
}

pub fn (mut p PgSnapshots) history(puuid string, queue string, since time.Time) ![]LpSnapshot {
	rows := p.db.query('SELECT extract(epoch FROM taken_at)::bigint, tier, division, lp, wins, losses FROM lp_snapshots WHERE puuid = $1 AND queue = $2 AND taken_at >= to_timestamp($3) ORDER BY taken_at',
		puuid, queue, epoch(since))!
	return rows.map(LpSnapshot{
		puuid:    puuid
		queue:    queue
		taken_at: from_epoch(col(it, 0))
		tier:     col(it, 1)
		division: col(it, 2)
		lp:       col(it, 3).int()
		wins:     col(it, 4).int()
		losses:   col(it, 5).int()
	})
}

pub fn (mut p PgSnapshots) latest_before(puuid string, queue string, t time.Time) !(LpSnapshot, bool) {
	rows := p.db.query('SELECT extract(epoch FROM taken_at)::bigint, tier, division, lp, wins, losses FROM lp_snapshots WHERE puuid = $1 AND queue = $2 AND taken_at < to_timestamp($3) ORDER BY taken_at DESC LIMIT 1',
		puuid, queue, epoch(t))!
	if rows.len == 0 {
		return LpSnapshot{}, false
	}
	r := rows[0]
	return LpSnapshot{
		puuid:    puuid
		queue:    queue
		taken_at: from_epoch(col(r, 0))
		tier:     col(r, 1)
		division: col(r, 2)
		lp:       col(r, 3).int()
		wins:     col(r, 4).int()
		losses:   col(r, 5).int()
	}, true
}
