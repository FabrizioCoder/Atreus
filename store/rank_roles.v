module store

import json2
import sync

// RankRoles is a server's rank roles setup (#46): the queue they follow, the lowest tier that
// gets a role, and the role Atreus created for each tier.
pub struct RankRoles {
pub:
	guild_id   u64
	queue      string         // RANKED_SOLO_5x5, RANKED_FLEX_SR
	min_tier   string         // IRON
	roles      map[string]u64 // tier → role ID
	created_by u64
}

pub interface RankRoleStore {
	// rank_roles is a server's setup; false when it has none.
mut:
	rank_roles(guild_id u64) !(RankRoles, bool)
	save_rank_roles(r RankRoles) !
	remove_rank_roles(guild_id u64) !
}

// MemoryRankRoles is RankRoleStore in memory, for tests and local runs.
@[heap]
pub struct MemoryRankRoles {
mut:
	mu   &sync.Mutex = sync.new_mutex()
	data map[u64]RankRoles
}

pub fn new_memory_rank_roles() &MemoryRankRoles {
	return &MemoryRankRoles{}
}

pub fn (mut m MemoryRankRoles) rank_roles(guild_id u64) !(RankRoles, bool) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if r := m.data[guild_id] {
		return r, true
	}
	return RankRoles{}, false
}

pub fn (mut m MemoryRankRoles) save_rank_roles(r RankRoles) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.data[r.guild_id] = r
}

pub fn (mut m MemoryRankRoles) remove_rank_roles(guild_id u64) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.data.delete(guild_id)
}

// PgRankRoles is RankRoleStore on PostgreSQL.
pub struct PgRankRoles {
mut:
	db &Pg
}

pub fn new_pg_rank_roles(db &Pg) &PgRankRoles {
	return &PgRankRoles{
		db: db
	}
}

pub fn (mut p PgRankRoles) rank_roles(guild_id u64) !(RankRoles, bool) {
	rows := p.db.query('SELECT queue, min_tier, roles::text, created_by FROM rank_roles WHERE guild_id = $1',
		guild_id.str())!
	if rows.len == 0 {
		return RankRoles{}, false
	}
	ids := json2.decode[map[string]string](col(rows[0], 2))!
	mut roles := map[string]u64{}
	for tier, id in ids {
		roles[tier] = id.u64()
	}
	return RankRoles{
		guild_id:   guild_id
		queue:      col(rows[0], 0)
		min_tier:   col(rows[0], 1)
		roles:      roles
		created_by: col(rows[0], 3).u64()
	}, true
}

pub fn (mut p PgRankRoles) save_rank_roles(r RankRoles) ! {
	// Role IDs are written as text: JSON numbers lose digits past 2^53.
	mut ids := map[string]string{}
	for tier, id in r.roles {
		ids[tier] = id.str()
	}
	p.db.exec('INSERT INTO rank_roles (guild_id, queue, min_tier, roles, created_by, updated_at) VALUES ($1, $2, $3, $4::jsonb, $5, now()) ON CONFLICT (guild_id) DO UPDATE SET queue = EXCLUDED.queue, min_tier = EXCLUDED.min_tier, roles = EXCLUDED.roles, updated_at = now()',
		r.guild_id.str(), r.queue, r.min_tier, json2.encode(ids), r.created_by.str())!
}

pub fn (mut p PgRankRoles) remove_rank_roles(guild_id u64) ! {
	p.db.exec('DELETE FROM rank_roles WHERE guild_id = $1', guild_id.str())!
}
