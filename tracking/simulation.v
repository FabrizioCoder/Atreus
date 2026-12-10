module tracking

import math
import riot
import store
import time

// A scripted Riot for the engine: players, the games they play and a clock. The simulation
// (#42) runs the real engine against it to measure the call budget per 1000 tracked accounts;
// the tests use it to check fan-out and deduplication call by call.

@[heap]
pub struct Clock {
pub mut:
	t time.Time
}

pub fn (c &Clock) now() time.Time {
	return c.t
}

pub struct SimGame {
pub:
	id      i64
	start   time.Time
	end     time.Time
	queue   int = 420
	players []string
}

// World answers the four calls the engine makes from its games, and counts them.
@[heap]
pub struct World {
pub:
	platform string = 'la1'
	// listed is how long after its end a match shows in match-v5.
	listed time.Duration = 90 * time.second
pub mut:
	clock    &Clock
	games    map[string][]SimGame // by player, oldest first
	by_id    map[i64]SimGame
	calls    map[string]int // by endpoint
	by_acct  map[string]int // calls about each player
	fetched  map[string]int // match-v5 detail calls per match
	fetch_at map[string]time.Time
	// Calls per 10 s window, per routing value.
	platform_b map[i64]int
	region_b   map[i64]int
	next_id    i64 = 1_000_000
	fail       int // the next `fail` calls fail
}

pub fn new_world(clock &Clock) &World {
	return &World{
		clock: clock
	}
}

// add_game schedules a game for `players`.
pub fn (mut w World) add_game(g SimGame) {
	w.by_id[g.id] = g
	for p in g.players {
		w.games[p] << g
	}
}

pub fn (w &World) match_id(id i64) string {
	return '${w.platform.to_upper()}_${id}'
}

fn (mut w World) count(endpoint string, routing string, puuid string) ! {
	if w.fail > 0 {
		w.fail--
		return error('scripted failure')
	}
	w.calls[endpoint]++
	if puuid != '' {
		w.by_acct[puuid]++
	}
	bucket := w.clock.t.unix() / 10
	if routing == 'platform' {
		w.platform_b[bucket]++
	} else {
		w.region_b[bucket]++
	}
}

pub fn (mut w World) active_game(platform string, puuid string) !(LiveGame, bool) {
	w.count('spectator', 'platform', puuid)!
	now := w.clock.t
	for g in w.games[puuid] {
		if g.start <= now && now < g.end {
			return LiveGame{
				id:    g.id
				queue: g.queue
				start: g.start
			}, true
		}
	}
	return LiveGame{}, false
}

pub fn (mut w World) match_ids(platform string, puuid string, count int) ![]string {
	w.count('match-ids', 'region', puuid)!
	now := w.clock.t
	games := w.games[puuid]
	mut out := []string{}
	for i := games.len - 1; i >= 0 && out.len < count; i-- {
		if games[i].end.add(w.listed) <= now {
			out << w.match_id(games[i].id)
		}
	}
	return out
}

pub fn (mut w World) match_by_id(id string) !riot.Match {
	w.count('match', 'region', '')!
	g := w.by_id[id.all_after('_').i64()] or { return error('404: no match ${id}') }
	w.fetched[id]++
	if id !in w.fetch_at {
		w.fetch_at[id] = w.clock.t
	}
	mut players := g.players.clone()
	for players.len < 10 {
		players << 'stranger-${g.id}-${players.len}'
	}
	return riot.Match{
		metadata: riot.MatchMetadata{
			match_id:     id
			participants: players
		}
		info:     riot.MatchInfo{
			game_id:              g.id
			game_start_timestamp: g.start.unix_milli()
			game_end_timestamp:   g.end.unix_milli()
			platform_id:          w.platform.to_upper()
			queue_id:             g.queue
			participants:         players.map(riot.Participant{
				puuid:       it
				champion_id: 100 + players.index(it)
				team_id:     if players.index(it) < 5 { 100 } else { 200 }
				win:         players.index(it) < 5
			})
		}
	}
}

// league_entries: a ranked solo standing that moves 20 LP per game ended so far.
pub fn (mut w World) league_entries(platform string, puuid string) ![]riot.LeagueEntry {
	w.count('league', 'platform', puuid)!
	mut played := 0
	for g in w.games[puuid] {
		if g.end <= w.clock.t && g.queue == 420 {
			played++
		}
	}
	return [
		riot.LeagueEntry{
			queue_type:    'RANKED_SOLO_5x5'
			tier:          'GOLD'
			rank:          'II'
			league_points: (played * 20) % 100
			wins:          played
		},
	]
}

// SimOptions describes a simulated population. Profiles: grinders play two sessions a day in
// duos (their matches are shared), regulars most evenings, casuals now and then, and the rest
// does not play at all during the simulation.
@[params]
pub struct SimOptions {
pub:
	accounts  int = 1000
	days      int = 2 // measured, after a day of warm-up
	seed      u64 = 42
	policy    Policy
	tick      time.Duration = 15 * time.second
	followers int           = 2 // guild channels per account
	grinders  f64           = 0.10
	regulars  f64           = 0.25
	casuals   f64           = 0.25
	// limit is the calls per 10 s a routing value allows (0: unlimited). With `guard`, the
	// budget guard (#52) watches the simulated windows and stretches the intervals.
	limit int
	guard bool
}

pub struct SimReport {
pub:
	accounts        int
	hours           f64
	calls           map[string]int // by endpoint, in the measured window
	platform_calls  int            // spectator and league-v4: the platform routing value
	region_calls    int            // match-v5: the regional routing value
	peak_platform   int            // most platform calls in one 10 s window
	peak_region     int
	games           int // every game of the simulation
	matches_found   int // games whose match was fetched
	duplicates      int // detail calls for a match fetched before
	notices         int
	expected_notice int // a notice per player of each game and guild channel following them
	idle_accounts   int
	idle_calls      int // calls about the accounts that never played, in the window
	// 10 s windows of the measured days where tracking went over its ceiling (70% of `limit`).
	over_platform int
	over_region   int
	// From a game's end to its match being fetched: for players the engine knew were active
	// (a game seen in the active window before this one), and for players coming back from
	// dormancy, whose first games wait for a dormant check.
	p50_latency   time.Duration
	p95_latency   time.Duration
	returning_p95 time.Duration
	returning_max time.Duration
}

pub fn (r SimReport) per_hour(n int) f64 {
	return f64(n) / r.hours
}

// idle_cost is the calls per hour an account that does not play costs.
pub fn (r SimReport) idle_cost() f64 {
	return if r.idle_accounts == 0 {
		0
	} else {
		f64(r.idle_calls) / f64(r.idle_accounts) / r.hours
	}
}

struct Rng {
mut:
	s u64
}

fn (mut r Rng) next() f64 {
	r.s = r.s * 6364136223846793005 + 1442695040888963407
	return f64(r.s >> 11) / f64(u64(1) << 53)
}

fn (mut r Rng) between(lo int, hi int) int {
	return lo + int(r.next() * f64(hi - lo + 1))
}

// simulate runs the engine over a simulated population and reports what it cost.
pub fn simulate(o SimOptions) !SimReport {
	start := time.unix(1_767_225_600) // a midnight UTC
	measure_from := start.add(24 * time.hour)
	end := measure_from.add(o.days * 24 * time.hour)
	mut clock := &Clock{
		t: start
	}
	mut world := new_world(clock)
	mut rng := Rng{
		s: o.seed
	}
	mut registry := store.new_memory_tracking()
	mut idle := map[string]bool{}
	n_grind := int(f64(o.accounts) * o.grinders) / 2 * 2
	n_reg := int(f64(o.accounts) * o.regulars)
	n_cas := int(f64(o.accounts) * o.casuals)
	for i in 0 .. o.accounts {
		puuid := 'p${i}'
		for f in 0 .. o.followers {
			registry.track(store.Subscription{
				guild_id:   u64(1 + (i + f * 7) % 50)
				channel_id: u64(100 + f)
				puuid:      puuid
				created_by: 1
			}, store.TrackedAccount{ platform: world.platform })!
		}
		mut a, _ := registry.account(puuid)!
		a.next_check = start.add(time.Duration(i64(rng.next() * f64(time.minute))))
		if i >= n_grind + n_reg + n_cas {
			// Idle accounts last played one to eight weeks ago.
			a.tier = store.tier_dormant
			a.last_checked = start.add(-time.hour)
			a.active_at = start.add(-time.Duration(i64((7 + rng.next() * 49) * f64(24 * time.hour))))
		}
		registry.save(a)!
	}
	days := o.days + 1
	for day in 0 .. days {
		midnight := start.add(day * 24 * time.hour)
		// Grinders, in duos: an afternoon and an evening session of four games.
		for i := 0; i < n_grind; i += 2 {
			for session_hour in [15, 20] {
				mut t := midnight.add(session_hour * time.hour +
					rng.between(0, 90) * time.minute)
				for _ in 0 .. 4 {
					t = sim_game(mut world, ['p${i}', 'p${i + 1}'], t, mut rng)
				}
			}
		}
		for i in n_grind .. n_grind + n_reg {
			if rng.next() < 0.6 {
				mut t := midnight.add(19 * time.hour + rng.between(0, 180) * time.minute)
				for _ in 0 .. 3 {
					t = sim_game(mut world, ['p${i}'], t, mut rng)
				}
			}
		}
		for i in n_grind + n_reg .. n_grind + n_reg + n_cas {
			if rng.next() < 0.25 {
				mut t := midnight.add(17 * time.hour + rng.between(0, 300) * time.minute)
				for _ in 0 .. 2 {
					t = sim_game(mut world, ['p${i}'], t, mut rng)
				}
			}
		}
	}
	for i in n_grind + n_reg + n_cas .. o.accounts {
		idle['p${i}'] = true
	}

	now := fn [clock] () time.Time {
		return clock.t
	}
	mut inner := store.new_memory_jobs()
	inner.now = now
	mut queue := &SimQueue{
		inner: inner
	}
	mut guard := new_guard(fn [world, clock, o] (routing string) !f64 {
		b := if routing == world.platform { world.platform_b } else { world.region_b }
		at := clock.t.unix() / 10
		return f64(if b[at] > b[at - 1] { b[at] } else { b[at - 1] }) / f64(o.limit)
	})
	routings := platform_routings(world.platform)
	mut engine := new_engine(registry, store.new_memory_snapshots(), queue, world,
		policy:   o.policy
		now:      now
		batch:    o.accounts
		slowdown: fn [guard, o] (platform string) f64 {
			return if o.guard && o.limit > 0 { guard.slowdown(platform) } else { 1.0 }
		}
	)
	mut before := map[string]int{}
	mut before_acct := map[string]int{}
	// After the measured window the clock keeps going, uncounted, until a returning player's
	// first game is surely found: every game of the simulation must be announced.
	drain := end.add(o.policy.dormant_max + o.policy.dormant_max / 5 + 30 * time.minute)
	mut after := map[string]int{}
	mut after_acct := map[string]int{}
	for clock.t < drain {
		if before.len == 0 && clock.t >= measure_from {
			before = world.calls.clone()
			before_acct = world.by_acct.clone()
		}
		if after.len == 0 && clock.t >= end {
			after = world.calls.clone()
			after_acct = world.by_acct.clone()
		}
		if o.guard && o.limit > 0 {
			guard.update(routings)
		}
		engine.poll_due()!
		for {
			job, ok := queue.claim('sim', [job_match], time.minute)!
			if !ok {
				break
			}
			engine.handle_match(job)!
			queue.complete(job.id, 'sim')!
		}
		clock.t = clock.t.add(o.tick)
	}

	mut calls := map[string]int{}
	for k, v in after {
		calls[k] = v - before[k]
	}
	mut idle_calls := 0
	for p, _ in idle {
		idle_calls += after_acct[p] - before_acct[p]
	}
	mut expected := 0
	mut found := 0
	mut duplicates := 0
	mut steady := []time.Duration{}
	mut returning := []time.Duration{}
	for _, g in world.by_id {
		expected += g.players.len * o.followers
		id := world.match_id(g.id)
		n := world.fetched[id]
		if n > 0 {
			found++
			duplicates += n - 1
		}
		at := world.fetch_at[id] or { continue }
		if g.end < measure_from || g.end >= end {
			continue
		}
		if world.played_before(g.players[0], g.start, o.policy.active_for) {
			steady << at - g.end
		} else {
			returning << at - g.end
		}
	}
	steady.sort(a < b)
	returning.sort(a < b)
	return SimReport{
		accounts:        o.accounts
		hours:           f64(o.days * 24)
		calls:           calls
		platform_calls:  calls['spectator'] + calls['league']
		region_calls:    calls['match-ids'] + calls['match']
		peak_platform:   peak(world.platform_b, measure_from, end)
		peak_region:     peak(world.region_b, measure_from, end)
		games:           world.by_id.len
		matches_found:   found
		duplicates:      duplicates
		notices:         queue.pending(notice_match)!
		expected_notice: expected
		idle_accounts:   idle.len
		idle_calls:      idle_calls
		over_platform:   over(world.platform_b, measure_from, end, o.limit)
		over_region:     over(world.region_b, measure_from, end, o.limit)
		p50_latency:     quantile(steady, 0.5)
		p95_latency:     quantile(steady, 0.95)
		returning_p95:   quantile(returning, 0.95)
		returning_max:   quantile(returning, 1.0)
	}
}

// SimQueue keeps notices apart: nothing works them in the simulation, and a growing pile of
// them would slow every claim of the in-memory queue.
@[heap]
struct SimQueue {
mut:
	inner   &store.MemoryJobs
	notices map[string]bool
}

fn (mut q SimQueue) enqueue(j store.NewJob) !bool {
	if j.kind != notice_match {
		return q.inner.enqueue(j)
	}
	if j.key in q.notices {
		return false
	}
	q.notices[j.key] = true
	return true
}

fn (mut q SimQueue) claim(worker string, kinds []string, lease time.Duration) !(store.Job, bool) {
	return q.inner.claim(worker, kinds, lease)
}

fn (mut q SimQueue) extend(id i64, worker string, lease time.Duration) !bool {
	return q.inner.extend(id, worker, lease)
}

fn (mut q SimQueue) complete(id i64, worker string) !bool {
	return q.inner.complete(id, worker)
}

fn (mut q SimQueue) fail(id i64, worker string, reason string, retry_in time.Duration) !bool {
	return q.inner.fail(id, worker, reason, retry_in)
}

fn (mut q SimQueue) dead(limit int) ![]store.DeadJob {
	return q.inner.dead(limit)
}

fn (mut q SimQueue) pending(kind string) !int {
	return if kind == notice_match { q.notices.len } else { q.inner.pending(kind) }
}

// played_before tells whether the player finished a game in the `window` before `t` and the
// engine had seen it by `t`: the engine knew the player was active.
fn (w &World) played_before(puuid string, t time.Time, window time.Duration) bool {
	for g in w.games[puuid] {
		seen := w.fetch_at[w.match_id(g.id)] or { continue }
		if g.end <= t && t - g.end < window && seen <= t {
			return true
		}
	}
	return false
}

// sim_game adds a game of 22 to 38 minutes starting at `t` and returns when the next one starts
// (4 to 8 minutes of queue and champion select later).
fn sim_game(mut w World, players []string, t time.Time, mut rng Rng) time.Time {
	length := rng.between(22, 38) * time.minute
	w.next_id++
	w.add_game(SimGame{
		id:      w.next_id
		start:   t
		end:     t.add(length)
		players: players
	})
	return t.add(length + rng.between(4, 8) * time.minute)
}

fn peak(buckets map[i64]int, from time.Time, to time.Time) int {
	mut most := 0
	for b, n in buckets {
		if b >= from.unix() / 10 && b < to.unix() / 10 && n > most {
			most = n
		}
	}
	return most
}

// over counts the windows past 70% of `limit`, tracking's ceiling.
fn over(buckets map[i64]int, from time.Time, to time.Time, limit int) int {
	if limit <= 0 {
		return 0
	}
	mut n := 0
	for b, calls in buckets {
		if b >= from.unix() / 10 && b < to.unix() / 10 && f64(calls) > 0.7 * f64(limit) {
			n++
		}
	}
	return n
}

fn quantile(sorted []time.Duration, q f64) time.Duration {
	if sorted.len == 0 {
		return 0
	}
	return sorted[math.min(sorted.len - 1, int(f64(sorted.len) * q))]
}

// table is the report as the Markdown table in docs/tracking.md.
pub fn (r SimReport) table() string {
	mut s := '| | Platform (spectator, league-v4) | Region (match-v5) |\n|---|---:|---:|\n'
	s += '| Calls per hour | ${r.per_hour(r.platform_calls):.0f} | ${r.per_hour(r.region_calls):.0f} |\n'
	s += '| Average per 10 s | ${r.per_hour(r.platform_calls) / 360:.2f} | ${r.per_hour(r.region_calls) / 360:.2f} |\n'
	s += '| Busiest 10 s | ${r.peak_platform} | ${r.peak_region} |\n'
	return s
}
