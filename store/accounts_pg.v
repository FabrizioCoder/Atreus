module store

import time

// PgAccounts is Accounts on PostgreSQL.
pub struct PgAccounts {
mut:
	db &Pg
}

pub fn new_pg_accounts(db &Pg) &PgAccounts {
	return &PgAccounts{
		db: db
	}
}

// Closures capture by value in V: results leave a transaction through one of these.
@[heap]
struct TxOut {
mut:
	ok    bool
	count int
	err   IError = none
}

fn epoch(t time.Time) string {
	return t.unix().str()
}

fn from_epoch(s string) time.Time {
	return time.unix(s.i64())
}

pub fn (mut p PgAccounts) link(a LinkedAccount) ! {
	mut out := &TxOut{}
	p.db.tx(fn [a, mut out] (mut t PgTx) ! {
		id := a.discord_id.str()
		t.exec('INSERT INTO users (discord_id) VALUES ($1) ON CONFLICT DO NOTHING', id)!
		// Serializes links of one user, so the first account is the only primary.
		t.exec('SELECT 1 FROM users WHERE discord_id = $1 FOR UPDATE', id)!
		owner := t.query('SELECT discord_id FROM riot_accounts WHERE puuid = $1', a.puuid)!
		if owner.len > 0 {
			if col(owner[0], 0) != id {
				out.err = AccountTaken{}
				return
			}
			t.exec('UPDATE riot_accounts SET game_name = $2, tag_line = $3, platform = $4 WHERE puuid = $1',
				a.puuid, a.game_name, a.tag_line, a.platform)!
			return
		}
		n := col(t.query('SELECT count(*) FROM riot_accounts WHERE discord_id = $1', id)![0], 0).int()
		if n >= max_accounts {
			out.err = TooManyAccounts{}
			return
		}
		t.exec('INSERT INTO riot_accounts (discord_id, puuid, platform, game_name, tag_line, is_primary) VALUES ($1, $2, $3, $4, $5, $6)',
			id, a.puuid, a.platform, a.game_name, a.tag_line, (n == 0).str())!
	}) or {
		// Two users linking the same account at once: the unique constraint decides.
		if err.msg().contains('riot_accounts_puuid_key') {
			return AccountTaken{}
		}
		return err
	}
	if out.err !is none {
		return out.err
	}
}

pub fn (mut p PgAccounts) owner(puuid string) !u64 {
	rows := p.db.query('SELECT discord_id FROM riot_accounts WHERE puuid = $1', puuid)!
	return if rows.len > 0 { col(rows[0], 0).u64() } else { 0 }
}

pub fn (mut p PgAccounts) accounts(discord_id u64) ![]LinkedAccount {
	rows := p.db.query('SELECT puuid, platform, game_name, tag_line, is_primary, extract(epoch FROM linked_at)::bigint FROM riot_accounts WHERE discord_id = $1 ORDER BY is_primary DESC, linked_at, id',
		discord_id.str())!
	return rows.map(LinkedAccount{
		discord_id: discord_id
		puuid:      col(it, 0)
		platform:   col(it, 1)
		game_name:  col(it, 2)
		tag_line:   col(it, 3)
		is_primary: col(it, 4) == 't'
		linked_at:  from_epoch(col(it, 5))
	})
}

pub fn (mut p PgAccounts) set_primary(discord_id u64, puuid string) !bool {
	mut out := &TxOut{}
	p.db.tx(fn [discord_id, puuid, mut out] (mut t PgTx) ! {
		id := discord_id.str()
		has := t.query('SELECT 1 FROM riot_accounts WHERE discord_id = $1 AND puuid = $2 FOR UPDATE',
			id, puuid)!
		if has.len == 0 {
			return
		}
		// Clear first: the partial unique index allows one primary at a time.
		t.exec('UPDATE riot_accounts SET is_primary = false WHERE discord_id = $1 AND is_primary',
			id)!
		t.exec('UPDATE riot_accounts SET is_primary = true WHERE discord_id = $1 AND puuid = $2',
			id, puuid)!
		out.ok = true
	})!
	return out.ok
}

pub fn (mut p PgAccounts) unlink(discord_id u64, puuid string) !bool {
	mut out := &TxOut{}
	p.db.tx(fn [discord_id, puuid, mut out] (mut t PgTx) ! {
		id := discord_id.str()
		gone := t.query('DELETE FROM riot_accounts WHERE discord_id = $1 AND puuid = $2 RETURNING is_primary',
			id, puuid)!
		if gone.len == 0 {
			return
		}
		out.ok = true
		if col(gone[0], 0) == 't' {
			t.exec('UPDATE riot_accounts SET is_primary = true WHERE id = (SELECT id FROM riot_accounts WHERE discord_id = $1 ORDER BY linked_at, id LIMIT 1)',
				id)!
		}
	})!
	return out.ok
}

pub fn (mut p PgAccounts) open_challenge(c Challenge) ! {
	p.db.exec('INSERT INTO link_challenges (discord_id, puuid, platform, game_name, tag_line, icon_id, expires_at) VALUES ($1, $2, $3, $4, $5, $6, to_timestamp($7)) ON CONFLICT (discord_id) DO UPDATE SET puuid = EXCLUDED.puuid, platform = EXCLUDED.platform, game_name = EXCLUDED.game_name, tag_line = EXCLUDED.tag_line, icon_id = EXCLUDED.icon_id, expires_at = EXCLUDED.expires_at, created_at = now()',
		c.discord_id.str(), c.puuid, c.platform, c.game_name, c.tag_line, c.icon_id.str(),
		epoch(c.expires_at))!
}

pub fn (mut p PgAccounts) challenge(discord_id u64) !(Challenge, bool) {
	rows := p.db.query('SELECT puuid, platform, game_name, tag_line, icon_id, extract(epoch FROM expires_at)::bigint FROM link_challenges WHERE discord_id = $1 AND expires_at > now()',
		discord_id.str())!
	if rows.len == 0 {
		return Challenge{}, false
	}
	r := rows[0]
	return Challenge{
		discord_id: discord_id
		puuid:      col(r, 0)
		platform:   col(r, 1)
		game_name:  col(r, 2)
		tag_line:   col(r, 3)
		icon_id:    col(r, 4).int()
		expires_at: from_epoch(col(r, 5))
	}, true
}

pub fn (mut p PgAccounts) close_challenge(discord_id u64) ! {
	p.db.exec('DELETE FROM link_challenges WHERE discord_id = $1', discord_id.str())!
}

pub fn (mut p PgAccounts) set_locale(discord_id u64, locale string) ! {
	p.db.exec("INSERT INTO users (discord_id, locale) VALUES ($1, NULLIF($2, '')) ON CONFLICT (discord_id) DO UPDATE SET locale = EXCLUDED.locale",
		discord_id.str(), locale)!
}

pub fn (mut p PgAccounts) locale(discord_id u64) !string {
	rows := p.db.query('SELECT locale FROM users WHERE discord_id = $1', discord_id.str())!
	return if rows.len > 0 { col(rows[0], 0) } else { '' }
}

pub fn (mut p PgAccounts) set_head_to_head(discord_id u64, on bool) ! {
	p.db.exec('INSERT INTO users (discord_id, head_to_head) VALUES ($1, $2) ON CONFLICT (discord_id) DO UPDATE SET head_to_head = EXCLUDED.head_to_head',
		discord_id.str(), on.str())!
}

pub fn (mut p PgAccounts) head_to_head(discord_id u64) !bool {
	rows := p.db.query('SELECT head_to_head FROM users WHERE discord_id = $1', discord_id.str())!
	return rows.len > 0 && col(rows[0], 0) in ['t', 'true']
}

pub fn (mut p PgAccounts) set_duo_visible(discord_id u64, on bool) ! {
	p.db.exec('INSERT INTO users (discord_id, duo_visible) VALUES ($1, $2) ON CONFLICT (discord_id) DO UPDATE SET duo_visible = EXCLUDED.duo_visible',
		discord_id.str(), on.str())!
}

pub fn (mut p PgAccounts) duo_visible(discord_id u64) !bool {
	rows := p.db.query('SELECT duo_visible FROM users WHERE discord_id = $1', discord_id.str())!
	return rows.len > 0 && col(rows[0], 0) in ['t', 'true']
}

pub fn (mut p PgAccounts) set_lane_check(discord_id u64, on bool) ! {
	p.db.exec('INSERT INTO users (discord_id, lane_check) VALUES ($1, $2) ON CONFLICT (discord_id) DO UPDATE SET lane_check = EXCLUDED.lane_check',
		discord_id.str(), on.str())!
}

pub fn (mut p PgAccounts) lane_check(discord_id u64) !bool {
	rows := p.db.query('SELECT lane_check FROM users WHERE discord_id = $1', discord_id.str())!
	return rows.len > 0 && col(rows[0], 0) in ['t', 'true']
}

pub fn (mut p PgAccounts) lane_checkers(after u64, limit int) ![]u64 {
	rows := p.db.query('SELECT u.discord_id FROM users u WHERE u.lane_check AND u.discord_id > $1 AND EXISTS (SELECT 1 FROM riot_accounts r WHERE r.discord_id = u.discord_id) ORDER BY u.discord_id LIMIT $2',
		after.str(), limit.str())!
	return rows.map(col(it, 0).u64())
}

pub fn (mut p PgAccounts) lane_game(discord_id u64, game i64) !bool {
	rows := p.db.query('UPDATE users SET lane_check_game = $2 WHERE discord_id = $1 AND lane_check_game <> $2 RETURNING 1',
		discord_id.str(), game.str())!
	return rows.len > 0
}

pub fn (mut p PgAccounts) forget(discord_id u64) !int {
	mut out := &TxOut{}
	p.db.tx(fn [discord_id, mut out] (mut t PgTx) ! {
		id := discord_id.str()
		// Data derived from the user's accounts goes first, while the PUUIDs are known.
		t.exec('DELETE FROM lp_snapshots WHERE puuid IN (SELECT puuid FROM riot_accounts WHERE discord_id = $1)',
			id)!
		t.exec('DELETE FROM match_participants WHERE puuid IN (SELECT puuid FROM riot_accounts WHERE discord_id = $1)',
			id)!
		t.exec('DELETE FROM tracked_accounts WHERE puuid IN (SELECT puuid FROM riot_accounts WHERE discord_id = $1)',
			id)! // and their subscriptions
		// Feeds the user set up in a server stay, without their name on them.
		t.exec('UPDATE subscriptions SET created_by = 0 WHERE created_by = $1', id)!
		t.exec('UPDATE channel_feeds SET created_by = 0 WHERE created_by = $1', id)!
		out.count = t.query('DELETE FROM riot_accounts WHERE discord_id = $1 RETURNING 1',
			id)!.len
		t.exec('DELETE FROM link_challenges WHERE discord_id = $1', id)!
		t.exec('DELETE FROM users WHERE discord_id = $1', id)!
	})!
	return out.count
}

pub fn (mut p PgAccounts) expire_challenges() !int {
	return p.db.query('DELETE FROM link_challenges WHERE expires_at <= now() RETURNING 1')!.len
}
