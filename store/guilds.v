module store

import json2
import sync
import time

// GuildSettings is what a server chose with /settings (#27). Empty fields mean "not set".
pub struct GuildSettings {
pub:
	guild_id         u64
	locale           string // 'es' or 'en'; '' follows each user's Discord language
	default_platform string // la1, euw1…; '' asks the user
	feed_channel_id  u64    // 0: no feed channel
}

// Guilds holds guild settings (ADR-002: strong; readers may cache for 60 s and writes
// invalidate the cached copy).
pub interface Guilds {
mut:
	settings(guild_id u64) !GuildSettings
	save(s GuildSettings) !
	// forget removes the guild's settings, when the bot leaves it (#28).
	forget(guild_id u64) !
}

// MemoryGuilds is the in-memory Guilds for tests.
@[heap]
pub struct MemoryGuilds {
mut:
	mu   &sync.Mutex = sync.new_mutex()
	data map[u64]GuildSettings
}

pub fn new_memory_guilds() &MemoryGuilds {
	return &MemoryGuilds{}
}

pub fn (mut m MemoryGuilds) settings(guild_id u64) !GuildSettings {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.data[guild_id] or {
		GuildSettings{
			guild_id: guild_id
		}
	}
}

pub fn (mut m MemoryGuilds) save(s GuildSettings) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.data[s.guild_id] = s
}

pub fn (mut m MemoryGuilds) forget(guild_id u64) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.data.delete(guild_id)
}

// PgGuilds is Guilds on PostgreSQL.
pub struct PgGuilds {
mut:
	db &Pg
}

pub fn new_pg_guilds(db &Pg) &PgGuilds {
	return &PgGuilds{
		db: db
	}
}

pub fn (mut p PgGuilds) settings(guild_id u64) !GuildSettings {
	rows := p.db.query("SELECT coalesce(locale, ''), coalesce(default_platform, ''), coalesce(feed_channel_id, 0) FROM guild_settings WHERE guild_id = $1",
		guild_id.str())!
	if rows.len == 0 {
		return GuildSettings{
			guild_id: guild_id
		}
	}
	return GuildSettings{
		guild_id:         guild_id
		locale:           col(rows[0], 0)
		default_platform: col(rows[0], 1)
		feed_channel_id:  col(rows[0], 2).u64()
	}
}

pub fn (mut p PgGuilds) save(s GuildSettings) ! {
	p.db.exec("INSERT INTO guild_settings (guild_id, locale, default_platform, feed_channel_id, updated_at) VALUES ($1, NULLIF($2, ''), NULLIF($3, ''), NULLIF($4, '0')::bigint, now()) ON CONFLICT (guild_id) DO UPDATE SET locale = EXCLUDED.locale, default_platform = EXCLUDED.default_platform, feed_channel_id = EXCLUDED.feed_channel_id, updated_at = now()",
		s.guild_id.str(), s.locale, s.default_platform, s.feed_channel_id.str())!
}

pub fn (mut p PgGuilds) forget(guild_id u64) ! {
	p.db.exec('DELETE FROM guild_settings WHERE guild_id = $1', guild_id.str())!
	p.db.exec('DELETE FROM channel_feeds WHERE guild_id = $1', guild_id.str())!
	p.db.exec('DELETE FROM feed_posts WHERE guild_id = $1', guild_id.str())!
	p.db.exec('DELETE FROM rank_roles WHERE guild_id = $1', guild_id.str())!
}

// CachedGuilds keeps a copy of each guild's settings in Kv for 60 s, since every command reads
// them. Kv is Redis, shared by every process, and a save replaces the copy at once, so every
// process sees a change through /settings immediately; the TTL only bounds how long a change
// made straight in the database goes unseen (ADR-002).
pub struct CachedGuilds {
pub:
	ttl time.Duration = 60 * time.second
mut:
	inner Guilds
	kv    Kv
}

pub fn new_cached_guilds(inner Guilds, kv Kv) &CachedGuilds {
	return &CachedGuilds{
		inner: inner
		kv:    kv
	}
}

fn guild_key(id u64) string {
	return 'atreus:guild:${id}'
}

pub fn (mut c CachedGuilds) settings(guild_id u64) !GuildSettings {
	if got := c.kv.get(guild_key(guild_id)) {
		if got.found {
			if s := json2.decode[GuildSettings](got.value) {
				return s
			}
		}
	}
	s := c.inner.settings(guild_id)!
	c.kv.set(guild_key(guild_id), json2.encode(s), c.ttl) or {}
	return s
}

pub fn (mut c CachedGuilds) save(s GuildSettings) ! {
	c.inner.save(s)!
	c.kv.set(guild_key(s.guild_id), json2.encode(s), c.ttl) or {
		c.kv.del(guild_key(s.guild_id)) or {}
	}
}

pub fn (mut c CachedGuilds) forget(guild_id u64) ! {
	c.inner.forget(guild_id)!
	c.kv.del(guild_key(guild_id)) or {}
}
