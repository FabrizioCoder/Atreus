module store

import db.pg
import sync
import time

// The tracked players' games (#47, #48), in the `matches` and `match_participants` tables of
// the first migration. The tracking engine stores each match it handles once, with one row per
// tracked player in it; the other players are not stored. The live panel lists the latest
// games and the recaps add them up.

// StoredMatch is a row of `matches`.
pub struct StoredMatch {
pub:
	match_id   string
	platform   string // la1
	queue_id   int
	game_start time.Time
	duration_s int
	patch      string // 15.24
}

pub fn (m StoredMatch) game_end() time.Time {
	return m.game_start.add(m.duration_s * time.second)
}

// PlayerGame is a row of `match_participants`: one tracked player in one match.
pub struct PlayerGame {
pub:
	match_id    string
	puuid       string
	team_id     int
	champion_id int
	position    string // TOP, JUNGLE, MIDDLE, BOTTOM, UTILITY; '' when Riot gives none
	win         bool
	kills       int
	deaths      int
	assists     int
	cs          int
	gold        int
	damage      int
	vision      int
}

// PlayedGame is a player's row with its match.
pub struct PlayedGame {
pub:
	game   StoredMatch
	player PlayerGame
}

pub interface Matches {
	// save stores a match and its tracked players' rows. Saving it again adds only the rows
	// that were missing.
mut:
	save(m StoredMatch, players []PlayerGame) !
	// recent lists the games of these players that ended at `since` or later, the last to end
	// first, at most `limit`.
	recent(puuids []string, since time.Time, limit int) ![]PlayedGame
	// shared is recent, only for the games at least two of these players were in (#77).
	shared(puuids []string, since time.Time, limit int) ![]PlayedGame
	// of_match lists the stored players of a match; empty when it was not stored.
	of_match(match_id string) ![]PlayedGame
}

fn newest_first(a &PlayedGame, b &PlayedGame) int {
	ea := a.game.game_end()
	eb := b.game.game_end()
	if ea != eb {
		return if ea > eb { -1 } else { 1 }
	}
	if a.game.match_id != b.game.match_id {
		return compare_strings(a.game.match_id, b.game.match_id)
	}
	return compare_strings(a.player.puuid, b.player.puuid)
}

// MemoryMatches is Matches in memory, for tests and local runs.
@[heap]
pub struct MemoryMatches {
mut:
	mu      &sync.Mutex = sync.new_mutex()
	matches map[string]StoredMatch
	players map[string]PlayerGame // match_id + ':' + puuid
}

pub fn new_memory_matches() &MemoryMatches {
	return &MemoryMatches{}
}

pub fn (mut m MemoryMatches) save(g StoredMatch, players []PlayerGame) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if g.match_id !in m.matches {
		m.matches[g.match_id] = g
	}
	for p in players {
		key := '${p.match_id}:${p.puuid}'
		if key !in m.players {
			m.players[key] = p
		}
	}
}

pub fn (mut m MemoryMatches) recent(puuids []string, since time.Time, limit int) ![]PlayedGame {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut out := []PlayedGame{}
	for _, p in m.players {
		if p.puuid !in puuids {
			continue
		}
		g := m.matches[p.match_id] or { continue }
		if g.game_end() >= since {
			out << PlayedGame{
				game:   g
				player: p
			}
		}
	}
	out.sort_with_compare(newest_first)
	return if out.len > limit { out[..limit] } else { out }
}

pub fn (mut m MemoryMatches) shared(puuids []string, since time.Time, limit int) ![]PlayedGame {
	all := m.recent(puuids, since, max_int)!
	mut seen := map[string]int{}
	for g in all {
		seen[g.game.match_id]++
	}
	out := all.filter(seen[it.game.match_id] > 1)
	return if out.len > limit { out[..limit] } else { out }
}

pub fn (mut m MemoryMatches) of_match(match_id string) ![]PlayedGame {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	g := m.matches[match_id] or { return []PlayedGame{} }
	mut out := []PlayedGame{}
	for _, p in m.players {
		if p.match_id == match_id {
			out << PlayedGame{
				game:   g
				player: p
			}
		}
	}
	out.sort_with_compare(newest_first)
	return out
}

pub struct PgMatches {
mut:
	db &Pg
}

pub fn new_pg_matches(db &Pg) &PgMatches {
	return &PgMatches{
		db: db
	}
}

pub fn (mut p PgMatches) save(g StoredMatch, players []PlayerGame) ! {
	mut t := p.db.begin()! // not tx: see there what a closure keeps
	insert_match(mut t, g, players) or {
		t.rollback()
		return err
	}
	t.commit()!
}

fn insert_match(mut t PgTx, g StoredMatch, players []PlayerGame) ! {
	t.exec('INSERT INTO matches (match_id, platform, queue_id, game_start, duration_s, patch) VALUES ($1, $2, $3, to_timestamp($4), $5, $6) ON CONFLICT DO NOTHING',
		g.match_id, g.platform, g.queue_id.str(), epoch(g.game_start), g.duration_s.str(),
		g.patch)!
	for r in players {
		t.exec('INSERT INTO match_participants (match_id, puuid, team_id, champion_id, position, win, kills, deaths, assists, cs, gold, damage, vision) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13) ON CONFLICT DO NOTHING',
			r.match_id, r.puuid, r.team_id.str(), r.champion_id.str(), r.position,
			r.win.str(), r.kills.str(), r.deaths.str(), r.assists.str(), r.cs.str(),
			r.gold.str(), r.damage.str(), r.vision.str())!
	}
}

pub fn (mut p PgMatches) recent(puuids []string, since time.Time, limit int) ![]PlayedGame {
	if puuids.len == 0 {
		return []PlayedGame{}
	}
	rows := p.db.query('SELECT m.match_id, m.platform, m.queue_id, extract(epoch FROM m.game_start)::bigint, m.duration_s, m.patch, r.puuid, r.team_id, r.champion_id, r.position, r.win, r.kills, r.deaths, r.assists, r.cs, r.gold, r.damage, r.vision FROM match_participants r JOIN matches m ON m.match_id = r.match_id WHERE r.puuid = ANY($1::text[]) AND m.game_start + make_interval(secs => m.duration_s) >= to_timestamp($2) ORDER BY m.game_start + make_interval(secs => m.duration_s) DESC, m.match_id, r.puuid LIMIT $3',
		pg_text_array(puuids), epoch(since), limit.str())!
	return rows.map(played_of(it))
}

pub fn (mut p PgMatches) shared(puuids []string, since time.Time, limit int) ![]PlayedGame {
	if puuids.len < 2 {
		return []PlayedGame{}
	}
	rows := p.db.query('SELECT m.match_id, m.platform, m.queue_id, extract(epoch FROM m.game_start)::bigint, m.duration_s, m.patch, r.puuid, r.team_id, r.champion_id, r.position, r.win, r.kills, r.deaths, r.assists, r.cs, r.gold, r.damage, r.vision FROM match_participants r JOIN matches m ON m.match_id = r.match_id WHERE r.puuid = ANY($1::text[]) AND m.game_start + make_interval(secs => m.duration_s) >= to_timestamp($2) AND EXISTS (SELECT 1 FROM match_participants o WHERE o.match_id = r.match_id AND o.puuid = ANY($1::text[]) AND o.puuid <> r.puuid) ORDER BY m.game_start + make_interval(secs => m.duration_s) DESC, m.match_id, r.puuid LIMIT $3',
		pg_text_array(puuids), epoch(since), limit.str())!
	return rows.map(played_of(it))
}

pub fn (mut p PgMatches) of_match(match_id string) ![]PlayedGame {
	rows := p.db.query('SELECT m.match_id, m.platform, m.queue_id, extract(epoch FROM m.game_start)::bigint, m.duration_s, m.patch, r.puuid, r.team_id, r.champion_id, r.position, r.win, r.kills, r.deaths, r.assists, r.cs, r.gold, r.damage, r.vision FROM match_participants r JOIN matches m ON m.match_id = r.match_id WHERE r.match_id = $1 ORDER BY r.puuid',
		match_id)!
	return rows.map(played_of(it))
}

// played_of reads the columns of every query that lists played games, in this order.
fn played_of(row pg.Row) PlayedGame {
	return PlayedGame{
		game:   StoredMatch{
			match_id:   col(row, 0)
			platform:   col(row, 1)
			queue_id:   col(row, 2).int()
			game_start: from_epoch(col(row, 3))
			duration_s: col(row, 4).int()
			patch:      col(row, 5)
		}
		player: PlayerGame{
			match_id:    col(row, 0)
			puuid:       col(row, 6)
			team_id:     col(row, 7).int()
			champion_id: col(row, 8).int()
			position:    col(row, 9)
			win:         col(row, 10) == 't'
			kills:       col(row, 11).int()
			deaths:      col(row, 12).int()
			assists:     col(row, 13).int()
			cs:          col(row, 14).int()
			gold:        col(row, 15).int()
			damage:      col(row, 16).int()
			vision:      col(row, 17).int()
		}
	}
}
