module store

import db.pg
import sync
import time

// Tracking (#42): one registry of tracked accounts for every guild, and the subscriptions that
// say which guild channels hear about each one. An account followed by many guilds is polled
// once; its events fan out to every subscription.

// The polling tiers. `in_game` while the spectator API sees a game, `ended` right after it while
// the match is not listed yet, `active` after a recent game and `dormant` otherwise.
pub const tier_in_game = 'in_game'
pub const tier_ended = 'ended'
pub const tier_active = 'active'
pub const tier_dormant = 'dormant'
pub const tracking_tiers = [tier_in_game, tier_ended, tier_active, tier_dormant]

pub struct TrackedAccount {
pub mut:
	puuid         string
	platform      string
	game_name     string // the Riot ID when it was tracked
	tag_line      string
	tier          string = tier_active
	last_match_id string    // the newest match seen; '' until the first check
	last_checked  time.Time // zero: never
	next_check    time.Time
	active_at     time.Time // the last time a game was seen; zero: never
	game_id       i64       // the live game while in_game
	// What the spectator API said about that game, for the live panel (#47).
	game_queue    int
	game_champion int
	game_start    time.Time // zero while the game loads
}

pub struct Subscription {
pub:
	guild_id   u64
	channel_id u64
	puuid      string
	created_by u64
}

pub interface Tracking {
	// track subscribes a guild channel to an account, adding the account to the registry when
	// nobody followed it yet (its PUUID, platform and Riot ID). False when that subscription
	// existed.
mut:
	track(s Subscription, account TrackedAccount) !bool
	// untrack removes a subscription, and the account once nobody follows it. False when there
	// was no such subscription.
	untrack(guild_id u64, channel_id u64, puuid string) !bool
	subscriptions(puuid string) ![]Subscription
	guild_subscriptions(guild_id u64) ![]Subscription
	// guild_tracked lists the accounts a guild follows, each once.
	guild_tracked(guild_id u64) ![]TrackedAccount
	// guild_accounts counts the accounts a guild follows, for its quota (#52).
	guild_accounts(guild_id u64) !int
	// tracked_among keeps the PUUIDs that are in the registry.
	tracked_among(puuids []string) ![]string
	account(puuid string) !(TrackedAccount, bool)
	// claim_due takes up to `limit` accounts due at `now`, oldest first, and moves their next
	// check `lease` ahead so no other worker polls them; save sets the real next check.
	claim_due(now time.Time, limit int, lease time.Duration) ![]TrackedAccount
	save(a TrackedAccount) !
	// tier_counts counts the accounts in each tier.
	tier_counts() !map[string]int
}

// MemoryTracking is Tracking in memory, for tests and simulations.
pub struct MemoryTracking {
mut:
	mu       &sync.Mutex = sync.new_mutex()
	accounts map[string]TrackedAccount
	subs     []Subscription
}

pub fn new_memory_tracking() &MemoryTracking {
	return &MemoryTracking{}
}

pub fn (mut m MemoryTracking) track(s Subscription, account TrackedAccount) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if s.puuid !in m.accounts {
		m.accounts[s.puuid] = TrackedAccount{
			puuid:      s.puuid
			platform:   account.platform
			game_name:  account.game_name
			tag_line:   account.tag_line
			next_check: time.now()
		}
	}
	for sub in m.subs {
		if sub.guild_id == s.guild_id && sub.channel_id == s.channel_id && sub.puuid == s.puuid {
			return false
		}
	}
	m.subs << s
	return true
}

pub fn (mut m MemoryTracking) untrack(guild_id u64, channel_id u64, puuid string) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	before := m.subs.len
	m.subs = m.subs.filter(!(it.guild_id == guild_id && it.channel_id == channel_id
		&& it.puuid == puuid))
	if !m.subs.any(it.puuid == puuid) {
		m.accounts.delete(puuid)
	}
	return m.subs.len < before
}

pub fn (mut m MemoryTracking) subscriptions(puuid string) ![]Subscription {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut out := m.subs.filter(it.puuid == puuid)
	out.sort_with_compare(compare_subs)
	return out
}

pub fn (mut m MemoryTracking) guild_subscriptions(guild_id u64) ![]Subscription {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut out := m.subs.filter(it.guild_id == guild_id)
	out.sort_with_compare(compare_subs)
	return out
}

pub fn (mut m MemoryTracking) guild_tracked(guild_id u64) ![]TrackedAccount {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut seen := map[string]bool{}
	mut out := []TrackedAccount{}
	for s in m.subs {
		if s.guild_id == guild_id && !seen[s.puuid] {
			seen[s.puuid] = true
			if a := m.accounts[s.puuid] {
				out << a
			}
		}
	}
	out.sort(a.puuid < b.puuid)
	return out
}

fn compare_subs(a &Subscription, b &Subscription) int {
	if a.guild_id != b.guild_id {
		return if a.guild_id < b.guild_id { -1 } else { 1 }
	}
	if a.channel_id != b.channel_id {
		return if a.channel_id < b.channel_id { -1 } else { 1 }
	}
	return compare_strings(a.puuid, b.puuid)
}

pub fn (mut m MemoryTracking) guild_accounts(guild_id u64) !int {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut seen := map[string]bool{}
	for s in m.subs {
		if s.guild_id == guild_id {
			seen[s.puuid] = true
		}
	}
	return seen.len
}

pub fn (mut m MemoryTracking) tracked_among(puuids []string) ![]string {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return puuids.filter(it in m.accounts)
}

pub fn (mut m MemoryTracking) account(puuid string) !(TrackedAccount, bool) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	a := m.accounts[puuid] or { return TrackedAccount{}, false }
	return a, true
}

pub fn (mut m MemoryTracking) claim_due(now time.Time, limit int, lease time.Duration) ![]TrackedAccount {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut due := m.accounts.values().filter(it.next_check <= now)
	due.sort_with_compare(fn (a &TrackedAccount, b &TrackedAccount) int {
		if a.next_check != b.next_check {
			return if a.next_check < b.next_check { -1 } else { 1 }
		}
		return compare_strings(a.puuid, b.puuid)
	})
	if due.len > limit {
		due = due[..limit].clone()
	}
	for a in due {
		m.accounts[a.puuid] = TrackedAccount{
			...a
			next_check: now.add(lease)
		}
	}
	return due
}

pub fn (mut m MemoryTracking) save(a TrackedAccount) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if a.puuid in m.accounts {
		m.accounts[a.puuid] = a
	}
}

pub fn (mut m MemoryTracking) tier_counts() !map[string]int {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut out := map[string]int{}
	for t in tracking_tiers {
		out[t] = 0
	}
	for _, a in m.accounts {
		out[a.tier]++
	}
	return out
}

// PgTracking is Tracking on PostgreSQL.
pub struct PgTracking {
mut:
	db &Pg
}

pub fn new_pg_tracking(db &Pg) &PgTracking {
	return &PgTracking{
		db: db
	}
}

struct TrackOut {
mut:
	added bool
}

pub fn (mut p PgTracking) track(s Subscription, account TrackedAccount) !bool {
	mut out := &TrackOut{}
	p.db.tx(fn [s, account, mut out] (mut t PgTx) ! {
		t.exec('INSERT INTO tracked_accounts (puuid, platform, game_name, tag_line) VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING',
			s.puuid, account.platform, account.game_name, account.tag_line)!
		out.added = t.query('INSERT INTO subscriptions (guild_id, channel_id, puuid, created_by) VALUES ($1, $2, $3, $4) ON CONFLICT ON CONSTRAINT subscriptions_unique DO NOTHING RETURNING 1',
			s.guild_id.str(), s.channel_id.str(), s.puuid, s.created_by.str())!.len == 1
	})!
	return out.added
}

pub fn (mut p PgTracking) untrack(guild_id u64, channel_id u64, puuid string) !bool {
	mut out := &TrackOut{}
	p.db.tx(fn [guild_id, channel_id, puuid, mut out] (mut t PgTx) ! {
		out.added = t.query('DELETE FROM subscriptions WHERE guild_id = $1 AND channel_id = $2 AND puuid = $3 RETURNING 1',
			guild_id.str(), channel_id.str(), puuid)!.len == 1
		t.exec('DELETE FROM tracked_accounts WHERE puuid = $1 AND NOT EXISTS (SELECT 1 FROM subscriptions WHERE puuid = $1)',
			puuid)!
	})!
	return out.added
}

fn subscription_of(row pg.Row) Subscription {
	return Subscription{
		guild_id:   col(row, 0).u64()
		channel_id: col(row, 1).u64()
		puuid:      col(row, 2)
		created_by: col(row, 3).u64()
	}
}

pub fn (mut p PgTracking) subscriptions(puuid string) ![]Subscription {
	return p.db.query('SELECT guild_id, channel_id, puuid, created_by FROM subscriptions WHERE puuid = $1 ORDER BY guild_id, channel_id',
		puuid)!.map(subscription_of(it))
}

pub fn (mut p PgTracking) guild_subscriptions(guild_id u64) ![]Subscription {
	return p.db.query('SELECT guild_id, channel_id, puuid, created_by FROM subscriptions WHERE guild_id = $1 ORDER BY channel_id, puuid',
		guild_id.str())!.map(subscription_of(it))
}

pub fn (mut p PgTracking) guild_accounts(guild_id u64) !int {
	rows := p.db.query('SELECT count(DISTINCT puuid) FROM subscriptions WHERE guild_id = $1',
		guild_id.str())!
	return col(rows[0], 0).int()
}

pub fn (mut p PgTracking) tracked_among(puuids []string) ![]string {
	if puuids.len == 0 {
		return []string{}
	}
	found := p.db.query('SELECT puuid FROM tracked_accounts WHERE puuid = ANY($1::text[])',
		pg_text_array(puuids))!.map(col(it, 0))
	return puuids.filter(it in found)
}

pub fn (mut p PgTracking) guild_tracked(guild_id u64) ![]TrackedAccount {
	return p.db.query('SELECT t.puuid, t.platform, t.game_name, t.tag_line, t.tier, t.last_match_id, coalesce(extract(epoch FROM t.last_checked_at)::bigint, 0), extract(epoch FROM t.next_check_at)::bigint, coalesce(extract(epoch FROM t.active_at)::bigint, 0), t.game_id, t.game_queue, t.game_champion, coalesce(extract(epoch FROM t.game_start)::bigint, 0) FROM tracked_accounts t WHERE t.puuid IN (SELECT puuid FROM subscriptions WHERE guild_id = $1) ORDER BY t.puuid',
		guild_id.str())!.map(tracked_of(it))
}

// tracked_of reads the columns of every query that lists tracked accounts, in this order.
fn tracked_of(row pg.Row) TrackedAccount {
	return TrackedAccount{
		puuid:         col(row, 0)
		platform:      col(row, 1)
		game_name:     col(row, 2)
		tag_line:      col(row, 3)
		tier:          col(row, 4)
		last_match_id: col(row, 5)
		last_checked:  epoch_or_zero(col(row, 6))
		next_check:    from_epoch(col(row, 7))
		active_at:     epoch_or_zero(col(row, 8))
		game_id:       col(row, 9).i64()
		game_queue:    col(row, 10).int()
		game_champion: col(row, 11).int()
		game_start:    epoch_or_zero(col(row, 12))
	}
}

fn epoch_or_zero(s string) time.Time {
	return if s.i64() == 0 { time.Time{} } else { from_epoch(s) }
}

// epoch_or_null is a time for a nullable column: '' (read as NULL by NULLIF) when zero.
fn epoch_or_null(t time.Time) string {
	return if t.unix() <= 0 { '' } else { epoch(t) }
}

pub fn (mut p PgTracking) account(puuid string) !(TrackedAccount, bool) {
	rows := p.db.query('SELECT t.puuid, t.platform, t.game_name, t.tag_line, t.tier, t.last_match_id, coalesce(extract(epoch FROM t.last_checked_at)::bigint, 0), extract(epoch FROM t.next_check_at)::bigint, coalesce(extract(epoch FROM t.active_at)::bigint, 0), t.game_id, t.game_queue, t.game_champion, coalesce(extract(epoch FROM t.game_start)::bigint, 0) FROM tracked_accounts t WHERE t.puuid = $1',
		puuid)!
	if rows.len == 0 {
		return TrackedAccount{}, false
	}
	return tracked_of(rows[0]), true
}

pub fn (mut p PgTracking) claim_due(now time.Time, limit int, lease time.Duration) ![]TrackedAccount {
	// The lease moves next_check_at; RETURNING reads the old value from `due`, so the caller
	// sees when the account was due.
	return p.db.query('WITH due AS (SELECT puuid, next_check_at FROM tracked_accounts WHERE next_check_at <= to_timestamp($1) ORDER BY next_check_at, puuid LIMIT $2 FOR UPDATE SKIP LOCKED) UPDATE tracked_accounts t SET next_check_at = to_timestamp($1) + make_interval(secs => $3::double precision / 1000) FROM due WHERE t.puuid = due.puuid RETURNING t.puuid, t.platform, t.game_name, t.tag_line, t.tier, t.last_match_id, coalesce(extract(epoch FROM t.last_checked_at)::bigint, 0), extract(epoch FROM due.next_check_at)::bigint, coalesce(extract(epoch FROM t.active_at)::bigint, 0), t.game_id, t.game_queue, t.game_champion, coalesce(extract(epoch FROM t.game_start)::bigint, 0)',
		epoch(now), limit.str(), lease.milliseconds().str())!.map(tracked_of(it)).sorted_with_compare(fn (a &TrackedAccount, b &TrackedAccount) int {
		if a.next_check != b.next_check {
			return if a.next_check < b.next_check { -1 } else { 1 }
		}
		return compare_strings(a.puuid, b.puuid)
	})
}

pub fn (mut p PgTracking) save(a TrackedAccount) ! {
	p.db.exec('UPDATE tracked_accounts SET tier = $2, last_match_id = NULLIF($3, $8), last_checked_at = to_timestamp(NULLIF($4, $8)::bigint), next_check_at = to_timestamp($5), active_at = to_timestamp(NULLIF($6, $8)::bigint), game_id = $7, game_queue = $9, game_champion = $10, game_start = to_timestamp(NULLIF($11, $8)::bigint) WHERE puuid = $1',
		a.puuid, a.tier, a.last_match_id, epoch_or_null(a.last_checked), epoch(a.next_check),
		epoch_or_null(a.active_at), a.game_id.str(), '', a.game_queue.str(), a.game_champion.str(),
		epoch_or_null(a.game_start))!
}

pub fn (mut p PgTracking) tier_counts() !map[string]int {
	mut out := map[string]int{}
	for t in tracking_tiers {
		out[t] = 0
	}
	for row in p.db.query('SELECT tier, count(*) FROM tracked_accounts GROUP BY tier')! {
		out[col(row, 0)] = col(row, 1).int()
	}
	return out
}
