module store

import sync
import time

// Atreus' own statistics (#54, #55): the crawler's seeds, the raw matches of a few patches and
// the aggregates the commands read, in the `stat_*` tables of migration 0007. A match is kept
// once (its ID is the key). `aggregate` rebuilds a patch's aggregates from its raw matches;
// both implementations follow the same rules, and the contract test holds them to a sample
// counted by hand.

// stat_brackets are the minimum tiers aggregated: all, Emerald and above, Master and above.
pub const stat_brackets = [0, 5, 7]
pub const stat_tiers = ['IRON', 'BRONZE', 'SILVER', 'GOLD', 'PLATINUM', 'EMERALD', 'DIAMOND', 'MASTER',
	'GRANDMASTER', 'CHALLENGER']
// stat_duos are the teammates a role is paired with for synergies.
pub const stat_duos = {
	'BOTTOM':  ['UTILITY']
	'UTILITY': ['BOTTOM']
	'JUNGLE':  ['MIDDLE', 'TOP']
	'MIDDLE':  ['JUNGLE']
	'TOP':     ['JUNGLE']
}
pub const stat_choice_kinds = ['runes', 'shards', 'spells', 'core', 'boots', 'start', 'skills',
	'priority']

pub const pair_vs = 0 // against the lane opponent
pub const pair_with = 1 // with a duo teammate

// stat_tier is the number of a tier name: IRON 0 … CHALLENGER 9; -1 when unknown.
pub fn stat_tier(name string) int {
	return stat_tiers.index(name.to_upper())
}

// StatSeed is a player whose match history the crawler reads.
pub struct StatSeed {
pub:
	puuid      string
	platform   string
	tier       int
	next_crawl time.Time
	last_match time.Time // the newest game crawled; zero before the first crawl
}

// StatMatch is one stored match.
pub struct StatMatch {
pub:
	match_id string
	platform string
	patch    string
	tier     int
	game_end time.Time
	bans     []int // every champion banned, both teams
	timeline bool
}

// StatPlayer is one of a match's ten players. The choices are text so they group as they are;
// '' is "not known" and is left out of the aggregates.
pub struct StatPlayer {
pub:
	team     int
	role     string
	champion int
	win      bool
	opponent int
	runes    string
	shards   string
	spells   string
	core     string
	boots    string
	start    string
	skills   string
	priority string
}

fn (p StatPlayer) choice(kind string) string {
	return match kind {
		'runes' { p.runes }
		'shards' { p.shards }
		'spells' { p.spells }
		'core' { p.core }
		'boots' { p.boots }
		'start' { p.start }
		'skills' { p.skills }
		'priority' { p.priority }
		else { '' }
	}
}

pub struct StatTotal {
pub:
	patch   string
	bracket int
	matches int
	built   time.Time
}

pub struct ChampionStat {
pub:
	role     string
	champion int
	games    int
	wins     int
}

pub struct BanStat {
pub:
	champion int
	bans     int
}

pub struct PairStat {
pub:
	kind       int
	role       string
	champion   int
	other_role string
	other      int
	games      int
	wins       int
}

pub struct ChoiceStat {
pub:
	kind   string
	choice string
	games  int
	wins   int
}

pub interface Stats {
	// add_seeds adds players not seeded yet, due at once, and updates the tier of the others;
	// it returns how many were new. `seen` is when the ladder showed them.
mut:
	add_seeds(seeds []StatSeed, seen time.Time) !int
	// drop_seeds deletes the seeds of a platform last seen before `before` and returns how many.
	drop_seeds(platform string, before time.Time) !int
	// due_seeds claims up to `limit` seeds of a platform due at `now`: they are not due again
	// before `next`, so two crawlers never read the same player at once.
	due_seeds(platform string, now time.Time, limit int, next time.Time) ![]StatSeed
	// crawled records the newest game read for a seed and when to read it again.
	crawled(puuid string, last_match time.Time, next time.Time) !
	// unknown returns the IDs not stored yet, in their order.
	unknown(ids []string) ![]string
	// save stores a match and its players; false when it was stored already.
	save(m StatMatch, players []StatPlayer) !bool
	patch_matches(patch string) !int
	// aggregate rebuilds the aggregates of a patch from its stored matches.
	aggregate(patch string) !
	// patches are the aggregated patches, newest first, with their totals for every bracket.
	patches() ![]StatTotal
	champions(patch string, bracket int) ![]ChampionStat
	bans(patch string, bracket int) ![]BanStat
	pairs(patch string, bracket int, kind int, role string, champion int) ![]PairStat
	choices(patch string, bracket int, role string, champion int) ![]ChoiceStat
	// keep_patches deletes the raw matches and the aggregates of every other patch.
	keep_patches(patches []string) !int
}

// patch_less sorts '16.9' before '16.10'.
pub fn patch_less(a string, b string) bool {
	pa := a.split('.').map(it.int())
	pb := b.split('.').map(it.int())
	for i in 0 .. 2 {
		x := pa[i] or { 0 }
		y := pb[i] or { 0 }
		if x != y {
			return x < y
		}
	}
	return false
}

// MemoryStats keeps everything in maps, for tests and local runs.
@[heap]
pub struct MemoryStats {
mut:
	mu        &sync.Mutex = sync.new_mutex()
	seeds     map[string]StatSeed
	seen      map[string]time.Time // puuid → when the ladder last showed the seed
	matches   map[string]StatMatch
	players   map[string][]StatPlayer
	totals    map[string]StatTotal // patch|bracket
	champs    map[string][]ChampionStat
	ban_stats map[string][]BanStat
	pair_rows map[string][]PairStat
	choice    map[string][]ChoiceStat // patch|bracket|role|champion
}

pub fn new_memory_stats() &MemoryStats {
	return &MemoryStats{}
}

pub fn (mut m MemoryStats) add_seeds(seeds []StatSeed, seen time.Time) !int {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut added := 0
	for s in seeds {
		m.seen[s.puuid] = seen
		if old := m.seeds[s.puuid] {
			m.seeds[s.puuid] = StatSeed{
				...old
				tier: s.tier
			}
			continue
		}
		m.seeds[s.puuid] = StatSeed{
			...s
			last_match: time.Time{}
		}
		added++
	}
	return added
}

pub fn (mut m MemoryStats) drop_seeds(platform string, before time.Time) !int {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	gone := m.seeds.values().filter(it.platform == platform && m.seen[it.puuid] < before)
	for s in gone {
		m.seeds.delete(s.puuid)
		m.seen.delete(s.puuid)
	}
	return gone.len
}

pub fn (mut m MemoryStats) due_seeds(platform string, now time.Time, limit int, next time.Time) ![]StatSeed {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut due := m.seeds.values().filter(it.platform == platform && it.next_crawl <= now)
	due.sort_with_compare(fn (a &StatSeed, b &StatSeed) int {
		if a.next_crawl != b.next_crawl {
			return if a.next_crawl < b.next_crawl { -1 } else { 1 }
		}
		return compare_strings(a.puuid, b.puuid)
	})
	mut out := []StatSeed{}
	for s in due#[..limit] {
		claimed := StatSeed{
			...s
			next_crawl: next
		}
		m.seeds[s.puuid] = claimed
		out << claimed
	}
	out.sort(a.puuid < b.puuid)
	return out
}

pub fn (mut m MemoryStats) crawled(puuid string, last_match time.Time, next time.Time) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if old := m.seeds[puuid] {
		m.seeds[puuid] = StatSeed{
			...old
			last_match: if last_match > old.last_match { last_match } else { old.last_match }
			next_crawl: next
		}
	}
}

pub fn (mut m MemoryStats) unknown(ids []string) ![]string {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return ids.filter(it !in m.matches)
}

pub fn (mut m MemoryStats) save(sm StatMatch, players []StatPlayer) !bool {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	if sm.match_id in m.matches {
		return false
	}
	m.matches[sm.match_id] = sm
	m.players[sm.match_id] = players.clone()
	return true
}

pub fn (mut m MemoryStats) patch_matches(patch string) !int {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.matches.values().filter(it.patch == patch).len
}

fn stat_key(patch string, bracket int) string {
	return '${patch}|${bracket}'
}

struct Tally {
mut:
	games int
	wins  int
}

fn tally(mut tallies map[string]Tally, key string, win bool) {
	mut t := tallies[key] or { Tally{} }
	t.games++
	if win {
		t.wins++
	}
	tallies[key] = t
}

pub fn (mut m MemoryStats) aggregate(patch string) ! {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	for k in m.choice.keys() {
		if k.starts_with('${patch}|') {
			m.choice.delete(k)
		}
	}
	for bracket in stat_brackets {
		key := stat_key(patch, bracket)
		ms := m.matches.values().filter(it.patch == patch && it.tier >= bracket)
		mut champs := map[string]Tally{}
		mut bans := map[int]int{}
		mut pairs := map[string]Tally{}
		mut choices := map[string]Tally{} // role|champion|kind|choice
		for sm in ms {
			mut banned := []int{}
			for b in sm.bans {
				if b !in banned {
					banned << b
					bans[b] = (bans[b] or { 0 }) + 1
				}
			}
			players := m.players[sm.match_id] or { []StatPlayer{} }
			for p in players {
				tally(mut champs, '${p.role}|${p.champion}', p.win)
				if p.opponent != 0 {
					tally(mut pairs, '${pair_vs}|${p.role}|${p.champion}|${p.role}|${p.opponent}',
						p.win)
				}
				duos := stat_duos[p.role] or { []string{} }
				for q in players {
					if q.team == p.team && q.role in duos {
						tally(mut pairs, '${pair_with}|${p.role}|${p.champion}|${q.role}|${q.champion}',
							p.win)
					}
				}
				for kind in stat_choice_kinds {
					c := p.choice(kind)
					if c != '' {
						tally(mut choices, '${p.role}|${p.champion}|${kind}|${c}', p.win)
					}
				}
			}
		}
		m.totals[key] = StatTotal{
			patch:   patch
			bracket: bracket
			matches: ms.len
			built:   time.now()
		}
		mut champ_rows := []ChampionStat{}
		for k, t in champs {
			parts := k.split('|')
			champ_rows << ChampionStat{parts[0], parts[1].int(), t.games, t.wins}
		}
		m.champs[key] = champ_rows
		mut ban_rows := []BanStat{}
		for champion, n in bans {
			ban_rows << BanStat{champion, n}
		}
		m.ban_stats[key] = ban_rows
		mut pair_rows := []PairStat{}
		for k, t in pairs {
			parts := k.split('|')
			pair_rows << PairStat{parts[0].int(), parts[1], parts[2].int(), parts[3], parts[4].int(), t.games, t.wins}
		}
		m.pair_rows[key] = pair_rows
		for k, t in choices {
			parts := k.split_nth('|', 4)
			ck := '${key}|${parts[0]}|${parts[1]}'
			mut rows := m.choice[ck] or { []ChoiceStat{} }
			rows << ChoiceStat{parts[2], parts[3], t.games, t.wins}
			m.choice[ck] = rows
		}
	}
}

pub fn (mut m MemoryStats) patches() ![]StatTotal {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut out := m.totals.values()
	sort_totals(mut out)
	return out
}

fn sort_totals(mut out []StatTotal) {
	out.sort_with_compare(fn (a &StatTotal, b &StatTotal) int {
		if a.patch != b.patch {
			return if patch_less(a.patch, b.patch) { 1 } else { -1 }
		}
		return a.bracket - b.bracket
	})
}

pub fn (mut m MemoryStats) champions(patch string, bracket int) ![]ChampionStat {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.champs[stat_key(patch, bracket)] or { []ChampionStat{} }
}

pub fn (mut m MemoryStats) bans(patch string, bracket int) ![]BanStat {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.ban_stats[stat_key(patch, bracket)] or { []BanStat{} }
}

pub fn (mut m MemoryStats) pairs(patch string, bracket int, kind int, role string, champion int) ![]PairStat {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	rows := m.pair_rows[stat_key(patch, bracket)] or { []PairStat{} }
	return rows.filter(it.kind == kind && it.role == role && it.champion == champion)
}

pub fn (mut m MemoryStats) choices(patch string, bracket int, role string, champion int) ![]ChoiceStat {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	return m.choice['${stat_key(patch, bracket)}|${role}|${champion}'] or { []ChoiceStat{} }
}

pub fn (mut m MemoryStats) keep_patches(patches []string) !int {
	m.mu.lock()
	defer {
		m.mu.unlock()
	}
	mut dropped := 0
	for id in m.matches.keys() {
		sm := m.matches[id] or { continue }
		if sm.patch !in patches {
			m.matches.delete(id)
			m.players.delete(id)
			dropped++
		}
	}
	for k in m.totals.keys() {
		if k.all_before('|') !in patches {
			m.totals.delete(k)
			m.champs.delete(k)
			m.ban_stats.delete(k)
			m.pair_rows.delete(k)
		}
	}
	for k in m.choice.keys() {
		if k.all_before('|') !in patches {
			m.choice.delete(k)
		}
	}
	return dropped
}

// PgStats keeps the statistics in PostgreSQL; the aggregates are built by SQL.
pub struct PgStats {
mut:
	db &Pg
}

pub fn new_pg_stats(db &Pg) &PgStats {
	return &PgStats{
		db: db
	}
}

fn pg_int_array(items []int) string {
	return '{' + items.map(it.str()).join(',') + '}'
}

pub fn (mut p PgStats) add_seeds(seeds []StatSeed, seen time.Time) !int {
	if seeds.len == 0 {
		return 0
	}
	rows := p.db.query('INSERT INTO stat_seeds (puuid, platform, tier, next_crawl_at, seen_at) SELECT s.puuid, s.platform, s.tier, to_timestamp(s.at), to_timestamp($5) FROM unnest($1::text[], $2::text[], $3::smallint[], $4::bigint[]) AS s(puuid, platform, tier, at) ON CONFLICT (puuid) DO UPDATE SET tier = EXCLUDED.tier, seen_at = EXCLUDED.seen_at RETURNING (xmax = 0)',
		pg_text_array(seeds.map(it.puuid)), pg_text_array(seeds.map(it.platform)),
		pg_int_array(seeds.map(it.tier)), '{' + seeds.map(epoch(it.next_crawl)).join(',') + '}',
		epoch(seen))!
	return rows.filter(col(it, 0) == 't').len
}

pub fn (mut p PgStats) drop_seeds(platform string, before time.Time) !int {
	return p.db.query('DELETE FROM stat_seeds WHERE platform = $1 AND seen_at < to_timestamp($2) RETURNING 1',
		platform, epoch(before))!.len
}

pub fn (mut p PgStats) due_seeds(platform string, now time.Time, limit int, next time.Time) ![]StatSeed {
	rows := p.db.query('UPDATE stat_seeds SET next_crawl_at = to_timestamp($4) WHERE puuid IN (SELECT puuid FROM stat_seeds WHERE platform = $1 AND next_crawl_at <= to_timestamp($2) ORDER BY next_crawl_at, puuid LIMIT $3 FOR UPDATE SKIP LOCKED) RETURNING puuid, platform, tier, coalesce(extract(epoch FROM last_match_at)::bigint, 0)',
		platform, epoch(now), limit.str(), epoch(next))!
	mut out := rows.map(StatSeed{
		puuid:      col(it, 0)
		platform:   col(it, 1)
		tier:       col(it, 2).int()
		next_crawl: next
		last_match: epoch_or_zero(col(it, 3))
	})
	out.sort(a.puuid < b.puuid)
	return out
}

pub fn (mut p PgStats) crawled(puuid string, last_match time.Time, next time.Time) ! {
	p.db.exec("UPDATE stat_seeds SET next_crawl_at = to_timestamp($2), last_match_at = greatest(last_match_at, to_timestamp(NULLIF($3, '')::bigint)) WHERE puuid = $1",
		puuid, epoch(next), epoch_or_null(last_match))!
}

pub fn (mut p PgStats) unknown(ids []string) ![]string {
	if ids.len == 0 {
		return []string{}
	}
	rows := p.db.query('SELECT match_id FROM stat_matches WHERE match_id = ANY($1::text[])',
		pg_text_array(ids))!
	known := rows.map(col(it, 0))
	return ids.filter(it !in known)
}

pub fn (mut p PgStats) save(m StatMatch, players []StatPlayer) !bool {
	mut t := p.db.begin()! // not tx: see there what a closure keeps
	stored := insert_stat_match(mut t, m, players) or {
		t.rollback()
		return err
	}
	t.commit()!
	return stored
}

fn insert_stat_match(mut t PgTx, m StatMatch, players []StatPlayer) !bool {
	rows := t.query('INSERT INTO stat_matches (match_id, platform, patch, tier, game_end, bans, timeline) VALUES ($1, $2, $3, $4, to_timestamp($5), $6::int[], $7) ON CONFLICT DO NOTHING RETURNING 1',
		m.match_id, m.platform, m.patch, m.tier.str(), epoch(m.game_end), pg_int_array(m.bans),
		m.timeline.str())!
	if rows.len == 0 {
		return false
	}
	for r in players {
		t.exec('INSERT INTO stat_players (match_id, team, role, champion, win, opponent, runes, shards, spells, core, boots, start, skills, priority) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)',
			m.match_id, r.team.str(), r.role, r.champion.str(), r.win.str(), r.opponent.str(),
			r.runes, r.shards, r.spells, r.core, r.boots, r.start, r.skills, r.priority)!
	}
	return true
}

pub fn (mut p PgStats) patch_matches(patch string) !int {
	rows := p.db.query('SELECT count(*) FROM stat_matches WHERE patch = $1', patch)!
	return col(rows[0], 0).int()
}

// aggregate rebuilds a patch in one transaction, so a reader sees the old numbers or the new.
pub fn (mut p PgStats) aggregate(patch string) ! {
	p.db.tx(fn [patch] (mut t PgTx) ! {
		t.exec('DELETE FROM stat_totals WHERE patch = $1', patch)!
		t.exec('DELETE FROM stat_champions WHERE patch = $1', patch)!
		t.exec('DELETE FROM stat_bans WHERE patch = $1', patch)!
		t.exec('DELETE FROM stat_pairs WHERE patch = $1', patch)!
		t.exec('DELETE FROM stat_choices WHERE patch = $1', patch)!
		t.exec('INSERT INTO stat_totals (patch, bracket, matches, built_at) SELECT $1, b.min, count(m.match_id), now() FROM (VALUES (0), (5), (7)) AS b(min) LEFT JOIN stat_matches m ON m.patch = $1 AND m.tier >= b.min GROUP BY b.min',
			patch)!
		t.exec('INSERT INTO stat_champions (patch, bracket, role, champion, games, wins) SELECT $1, b.min, p.role, p.champion, count(*), count(*) FILTER (WHERE p.win) FROM stat_players p JOIN stat_matches m ON m.match_id = p.match_id CROSS JOIN (VALUES (0), (5), (7)) AS b(min) WHERE m.patch = $1 AND m.tier >= b.min GROUP BY b.min, p.role, p.champion',
			patch)!
		t.exec('INSERT INTO stat_bans (patch, bracket, champion, bans) SELECT $1, b.min, x.champion, count(DISTINCT m.match_id) FROM stat_matches m CROSS JOIN LATERAL unnest(m.bans) AS x(champion) CROSS JOIN (VALUES (0), (5), (7)) AS b(min) WHERE m.patch = $1 AND m.tier >= b.min GROUP BY b.min, x.champion',
			patch)!
		t.exec('INSERT INTO stat_pairs (patch, bracket, kind, role, champion, other_role, other, games, wins) SELECT $1, b.min, 0, p.role, p.champion, p.role, p.opponent, count(*), count(*) FILTER (WHERE p.win) FROM stat_players p JOIN stat_matches m ON m.match_id = p.match_id CROSS JOIN (VALUES (0), (5), (7)) AS b(min) WHERE m.patch = $1 AND m.tier >= b.min AND p.opponent <> 0 GROUP BY b.min, p.role, p.champion, p.opponent',
			patch)!
		t.exec("INSERT INTO stat_pairs (patch, bracket, kind, role, champion, other_role, other, games, wins) SELECT $1, b.min, 1, p.role, p.champion, q.role, q.champion, count(*), count(*) FILTER (WHERE p.win) FROM stat_players p JOIN stat_players q ON q.match_id = p.match_id AND q.team = p.team JOIN (VALUES ('BOTTOM', 'UTILITY'), ('UTILITY', 'BOTTOM'), ('JUNGLE', 'MIDDLE'), ('JUNGLE', 'TOP'), ('MIDDLE', 'JUNGLE'), ('TOP', 'JUNGLE')) AS d(a, b) ON d.a = p.role AND d.b = q.role JOIN stat_matches m ON m.match_id = p.match_id CROSS JOIN (VALUES (0), (5), (7)) AS b(min) WHERE m.patch = $1 AND m.tier >= b.min GROUP BY b.min, p.role, p.champion, q.role, q.champion",
			patch)!
		t.exec("INSERT INTO stat_choices (patch, bracket, role, champion, kind, choice, games, wins) SELECT $1, b.min, p.role, p.champion, c.kind, c.choice, count(*), count(*) FILTER (WHERE p.win) FROM stat_players p JOIN stat_matches m ON m.match_id = p.match_id CROSS JOIN LATERAL (VALUES ('runes', p.runes), ('shards', p.shards), ('spells', p.spells), ('core', p.core), ('boots', p.boots), ('start', p.start), ('skills', p.skills), ('priority', p.priority)) AS c(kind, choice) CROSS JOIN (VALUES (0), (5), (7)) AS b(min) WHERE m.patch = $1 AND m.tier >= b.min AND c.choice <> '' GROUP BY b.min, p.role, p.champion, c.kind, c.choice",
			patch)!
	})!
}

pub fn (mut p PgStats) patches() ![]StatTotal {
	rows := p.db.query('SELECT patch, bracket, matches, extract(epoch FROM built_at)::bigint FROM stat_totals')!
	mut out := rows.map(StatTotal{
		patch:   col(it, 0)
		bracket: col(it, 1).int()
		matches: col(it, 2).int()
		built:   from_epoch(col(it, 3))
	})
	sort_totals(mut out)
	return out
}

pub fn (mut p PgStats) champions(patch string, bracket int) ![]ChampionStat {
	rows := p.db.query('SELECT role, champion, games, wins FROM stat_champions WHERE patch = $1 AND bracket = $2',
		patch, bracket.str())!
	return rows.map(ChampionStat{col(it, 0), col(it, 1).int(), col(it, 2).int(), col(it, 3).int()})
}

pub fn (mut p PgStats) bans(patch string, bracket int) ![]BanStat {
	rows := p.db.query('SELECT champion, bans FROM stat_bans WHERE patch = $1 AND bracket = $2',
		patch, bracket.str())!
	return rows.map(BanStat{col(it, 0).int(), col(it, 1).int()})
}

pub fn (mut p PgStats) pairs(patch string, bracket int, kind int, role string, champion int) ![]PairStat {
	rows := p.db.query('SELECT kind, role, champion, other_role, other, games, wins FROM stat_pairs WHERE patch = $1 AND bracket = $2 AND kind = $3 AND role = $4 AND champion = $5',
		patch, bracket.str(), kind.str(), role, champion.str())!
	return rows.map(PairStat{col(it, 0).int(), col(it, 1), col(it, 2).int(), col(it, 3), col(it, 4).int(), col(it, 5).int(), col(it, 6).int()})
}

pub fn (mut p PgStats) choices(patch string, bracket int, role string, champion int) ![]ChoiceStat {
	rows := p.db.query('SELECT kind, choice, games, wins FROM stat_choices WHERE patch = $1 AND bracket = $2 AND role = $3 AND champion = $4',
		patch, bracket.str(), role, champion.str())!
	return rows.map(ChoiceStat{col(it, 0), col(it, 1), col(it, 2).int(), col(it, 3).int()})
}

pub fn (mut p PgStats) keep_patches(patches []string) !int {
	keep := pg_text_array(patches)
	dropped := p.db.query('DELETE FROM stat_matches WHERE patch <> ALL($1::text[]) RETURNING 1',
		keep)!.len
	p.db.exec('DELETE FROM stat_totals WHERE patch <> ALL($1::text[])', keep)!
	p.db.exec('DELETE FROM stat_champions WHERE patch <> ALL($1::text[])', keep)!
	p.db.exec('DELETE FROM stat_bans WHERE patch <> ALL($1::text[])', keep)!
	p.db.exec('DELETE FROM stat_pairs WHERE patch <> ALL($1::text[])', keep)!
	p.db.exec('DELETE FROM stat_choices WHERE patch <> ALL($1::text[])', keep)!
	return dropped
}
