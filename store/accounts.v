module store

import sync
import time

// LinkedAccount is a Riot account a Discord user proved they own (#25, #26).
pub struct LinkedAccount {
pub:
	discord_id u64
	puuid      string
	platform   string // la1, euw1, kr…
	game_name  string
	tag_line   string
	is_primary bool
	linked_at  time.Time
}

pub fn (a LinkedAccount) riot_id() string {
	return '${a.game_name}#${a.tag_line}'
}

// Challenge is an open /link: the icon the user must equip before `expires_at` (#25).
pub struct Challenge {
pub:
	discord_id u64
	puuid      string
	platform   string
	game_name  string
	tag_line   string
	icon_id    int
	expires_at time.Time
}

// AccountTaken: the Riot account is linked to another Discord user. The other user is never
// named to the caller.
pub struct AccountTaken {
	Error
}

pub fn (e AccountTaken) msg() string {
	return 'this Riot account is linked to another Discord user'
}

// max_accounts caps how many Riot accounts one Discord user may link (#26).
pub const max_accounts = 10

// TooManyAccounts: the user already has max_accounts.
pub struct TooManyAccounts {
	Error
}

pub fn (e TooManyAccounts) msg() string {
	return 'at most ${max_accounts} linked accounts'
}

// Accounts holds users, linked Riot accounts and link challenges (ADR-002: strong
// consistency; a PUUID links to one Discord user).
pub interface Accounts {
	// link saves a verified account. The first one becomes the primary. Linking an account the
	// user already has refreshes its Riot ID.
mut:
	link(a LinkedAccount) !
	// accounts lists the user's accounts, the primary first.
	accounts(discord_id u64) ![]LinkedAccount
	// owner is the Discord user who linked `puuid`; 0 when nobody has.
	owner(puuid string) !u64
	// set_primary makes `puuid` the user's primary account; false if they do not have it.
	set_primary(discord_id u64, puuid string) !bool
	// unlink removes one account; when it was the primary, the oldest remaining one takes its
	// place. False if the user did not have it.
	unlink(discord_id u64, puuid string) !bool
	// open_challenge replaces the user's open challenge.
	open_challenge(c Challenge) !
	// challenge returns the user's open challenge, if it has not expired.
	challenge(discord_id u64) !(Challenge, bool)
	// close_challenge removes it, so it cannot be used twice.
	close_challenge(discord_id u64) !
	// set_locale saves the user's language ('' follows the server).
	set_locale(discord_id u64, locale string) !
	locale(discord_id u64) !string
	// set_head_to_head records whether the user agrees to show their games with other players in
	// /compare (#39); off until they turn it on.
	set_head_to_head(discord_id u64, on bool) !
	head_to_head(discord_id u64) !bool
	// set_duo_visible records whether /duo may suggest the user to others in the servers that
	// follow them (#78); off until they turn it on.
	set_duo_visible(discord_id u64, on bool) !
	duo_visible(discord_id u64) !bool
	// set_lane_check records whether the user wants a DM when their game starts (#58); off
	// until they turn it on.
	set_lane_check(discord_id u64, on bool) !
	lane_check(discord_id u64) !bool
	// lane_checkers are the users with Lane Check on and a linked account, by ID, after `after`.
	lane_checkers(after u64, limit int) ![]u64
	// lane_game records the game a Lane Check DM was sent for; false when it was already sent.
	lane_game(discord_id u64, game i64) !bool
	// forget removes everything stored about the user (#28) and says how many accounts it removed.
	forget(discord_id u64) !int
	// expire_challenges removes expired challenges (retention, #28).
	expire_challenges() !int
}

// MemoryAccounts is the in-memory Accounts for tests.
@[heap]
pub struct MemoryAccounts {
mut:
	mu         &sync.Mutex = sync.new_mutex()
	accts      []LinkedAccount
	challenges map[u64]Challenge
	locales    map[u64]string
	h2h        map[u64]bool
	duo        map[u64]bool
	lane       map[u64]bool
	lane_games map[u64]i64
	now        fn () time.Time = time.now
}

pub fn new_memory_accounts() &MemoryAccounts {
	return &MemoryAccounts{}
}

pub fn (mut m MemoryAccounts) link(a LinkedAccount) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut mine := 0
	for i, x in m.accts {
		if x.puuid == a.puuid {
			if x.discord_id != a.discord_id {
				return AccountTaken{}
			}
			m.accts[i] = LinkedAccount{
				...x
				game_name: a.game_name
				tag_line:  a.tag_line
				platform:  a.platform
			}
			return
		}
		if x.discord_id == a.discord_id {
			mine++
		}
	}
	if mine >= max_accounts {
		return TooManyAccounts{}
	}
	m.accts << LinkedAccount{
		...a
		is_primary: mine == 0
		linked_at:  m.now()
	}
}

pub fn (mut m MemoryAccounts) owner(puuid string) !u64 {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	for x in m.accts {
		if x.puuid == puuid {
			return x.discord_id
		}
	}
	return 0
}

pub fn (mut m MemoryAccounts) accounts(discord_id u64) ![]LinkedAccount {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut out := m.accts.filter(it.discord_id == discord_id)
	out.sort_with_compare(fn (a &LinkedAccount, b &LinkedAccount) int {
		if a.is_primary != b.is_primary {
			return if a.is_primary { -1 } else { 1 }
		}
		return if a.linked_at < b.linked_at { -1 } else { 1 }
	})
	return out
}

pub fn (mut m MemoryAccounts) set_primary(discord_id u64, puuid string) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if !m.accts.any(it.discord_id == discord_id && it.puuid == puuid) {
		return false
	}
	for i, x in m.accts {
		if x.discord_id == discord_id {
			m.accts[i] = LinkedAccount{
				...x
				is_primary: x.puuid == puuid
			}
		}
	}
	return true
}

pub fn (mut m MemoryAccounts) unlink(discord_id u64, puuid string) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut idx := -1
	for i, x in m.accts {
		if x.discord_id == discord_id && x.puuid == puuid {
			idx = i
		}
	}
	if idx < 0 {
		return false
	}
	was_primary := m.accts[idx].is_primary
	m.accts.delete(idx)
	if was_primary {
		mut oldest := -1
		for i, x in m.accts {
			if x.discord_id == discord_id && (oldest < 0 || x.linked_at < m.accts[oldest].linked_at) {
				oldest = i
			}
		}
		if oldest >= 0 {
			m.accts[oldest] = LinkedAccount{
				...m.accts[oldest]
				is_primary: true
			}
		}
	}
	return true
}

pub fn (mut m MemoryAccounts) open_challenge(c Challenge) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.challenges[c.discord_id] = c
}

pub fn (mut m MemoryAccounts) challenge(discord_id u64) !(Challenge, bool) {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	c := m.challenges[discord_id] or { return Challenge{}, false }
	if c.expires_at <= m.now() {
		return Challenge{}, false
	}
	return c, true
}

pub fn (mut m MemoryAccounts) close_challenge(discord_id u64) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.challenges.delete(discord_id)
}

pub fn (mut m MemoryAccounts) set_locale(discord_id u64, locale string) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.locales[discord_id] = locale
}

pub fn (mut m MemoryAccounts) locale(discord_id u64) !string {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.locales[discord_id] or { '' }
}

pub fn (mut m MemoryAccounts) set_head_to_head(discord_id u64, on bool) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.h2h[discord_id] = on
}

pub fn (mut m MemoryAccounts) head_to_head(discord_id u64) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.h2h[discord_id] or { false }
}

pub fn (mut m MemoryAccounts) set_duo_visible(discord_id u64, on bool) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.duo[discord_id] = on
}

pub fn (mut m MemoryAccounts) duo_visible(discord_id u64) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.duo[discord_id] or { false }
}

pub fn (mut m MemoryAccounts) set_lane_check(discord_id u64, on bool) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	m.lane[discord_id] = on
}

pub fn (mut m MemoryAccounts) lane_check(discord_id u64) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.lane[discord_id] or { false }
}

pub fn (mut m MemoryAccounts) lane_checkers(after u64, limit int) ![]u64 {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut out := []u64{}
	for id, on in m.lane {
		if on && id > after && m.accts.any(it.discord_id == id) {
			out << id
		}
	}
	out.sort()
	return out#[..limit].clone()
}

pub fn (mut m MemoryAccounts) lane_game(discord_id u64, game i64) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if (m.lane_games[discord_id] or { 0 }) == game {
		return false
	}
	m.lane_games[discord_id] = game
	return true
}

pub fn (mut m MemoryAccounts) forget(discord_id u64) !int {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	before := m.accts.len
	m.accts = m.accts.filter(it.discord_id != discord_id)
	m.challenges.delete(discord_id)
	m.locales.delete(discord_id)
	m.h2h.delete(discord_id)
	m.duo.delete(discord_id)
	m.lane.delete(discord_id)
	m.lane_games.delete(discord_id)
	return before - m.accts.len
}

pub fn (mut m MemoryAccounts) expire_challenges() !int {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	now := m.now()
	mut gone := []u64{}
	for id, c in m.challenges {
		if c.expires_at <= now {
			gone << id
		}
	}
	for id in gone {
		m.challenges.delete(id)
	}
	return gone.len
}
