module tracking

import store
import time

const t0 = time.unix(1_767_225_600)

struct Rig {
mut:
	clock    &Clock
	world    &World
	registry &store.MemoryTracking
	snaps    &store.MemorySnapshots
	queue    &store.MemoryJobs
	engine   &Engine
}

fn rig() Rig {
	mut clock := &Clock{
		t: t0
	}
	now := fn [clock] () time.Time {
		return clock.t
	}
	mut world := new_world(clock)
	mut registry := store.new_memory_tracking()
	mut snaps := store.new_memory_snapshots()
	mut queue := store.new_memory_jobs()
	queue.now = now
	engine := new_engine(registry, snaps, queue, world, now: now)
	return Rig{
		clock:    clock
		world:    world
		registry: registry
		snaps:    snaps
		queue:    queue
		engine:   engine
	}
}

fn (mut r Rig) follow(puuid string, guilds ...u64) {
	for g in guilds {
		r.registry.track(store.Subscription{
			guild_id:   g
			channel_id: g * 10
			puuid:      puuid
			created_by: 1
		}, store.TrackedAccount{ platform: 'la1' }) or { panic(err) }
	}
	mut a, _ := r.registry.account(puuid) or { panic(err) }
	a.next_check = r.clock.t
	r.registry.save(a) or { panic(err) }
}

// run moves the clock by `step` until `until`, polling and working match jobs on the way.
fn (mut r Rig) run(until time.Time, step time.Duration) {
	for r.clock.t < until {
		r.engine.poll_due() or { panic(err) }
		r.work()
		r.clock.t = r.clock.t.add(step)
	}
}

fn (mut r Rig) work() {
	for {
		job, ok := r.queue.claim('t', [job_match], time.minute) or { panic(err) }
		if !ok {
			return
		}
		r.engine.handle_match(job) or { panic(err) }
		r.queue.complete(job.id, 't') or { panic(err) }
	}
}

fn (mut r Rig) account(puuid string) store.TrackedAccount {
	a, _ := r.registry.account(puuid) or { panic(err) }
	return a
}

fn test_dormant_interval_grows_with_idleness() {
	p := Policy{}
	assert p.dormant_every(4 * time.hour) == 15 * time.minute
	assert p.dormant_every(24 * time.hour) == 30 * time.minute
	assert p.dormant_every(48 * time.hour) == time.hour
	assert p.dormant_every(30 * 24 * time.hour) == 6 * time.hour
}

fn test_tiers_follow_a_game() {
	mut r := rig()
	r.world.add_game(SimGame{
		id:      1
		start:   t0.add(-48 * time.hour)
		end:     t0.add(-47 * time.hour)
		players: ['a']
	})
	r.world.add_game(SimGame{
		id:      2
		start:   t0.add(10 * time.minute)
		end:     t0.add(40 * time.minute)
		players: ['a']
	})
	r.follow('a', 1)
	// First check: the old match is the baseline and is never announced.
	r.run(t0.add(time.second), time.second)
	mut a := r.account('a')
	assert a.tier == store.tier_active && a.last_match_id == 'LA1_1'
	assert r.queue.pending(job_match)! == 0
	r.run(t0.add(15 * time.minute), 15 * time.second)
	a = r.account('a')
	assert a.tier == store.tier_in_game && a.game_id == 2
	// The game ends; the match is listed 90 s later and the next check finds it.
	r.run(t0.add(45 * time.minute), 15 * time.second)
	a = r.account('a')
	assert a.tier == store.tier_active && a.last_match_id == 'LA1_2' && a.game_id == 0
	assert r.world.fetched == {
		'LA1_2': 1
	}
	assert r.queue.pending(notice_match)! == 1
	// Three hours without a game: dormant, and checked rarely.
	r.run(t0.add(4 * time.hour), time.minute)
	a = r.account('a')
	assert a.tier == store.tier_dormant
	assert a.next_check - r.clock.t <= 19 * time.minute
}

// One account in N guilds costs one set of API calls; the result fans out to every guild.
fn test_one_account_in_many_guilds_costs_one_set_of_calls() {
	mut r := rig()
	r.world.add_game(SimGame{
		id:      7
		start:   t0.add(5 * time.minute)
		end:     t0.add(35 * time.minute)
		players: ['a']
	})
	r.follow('a', 1, 2, 3)
	r.run(t0.add(time.hour), 15 * time.second)
	solo := r.world.calls.clone()

	mut alone := rig()
	alone.world.add_game(SimGame{
		id:      7
		start:   t0.add(5 * time.minute)
		end:     t0.add(35 * time.minute)
		players: ['a']
	})
	alone.follow('a', 1)
	alone.run(t0.add(time.hour), 15 * time.second)
	assert solo == alone.world.calls, 'three guilds cost what one does'
	assert solo['match'] == 1 && solo['league'] == 2, 'the baseline and the game'
	assert r.queue.pending(notice_match)! == 3
	assert alone.queue.pending(notice_match)! == 1
}

// One match shared by N tracked accounts costs one match-v5 detail call.
fn test_shared_match_is_fetched_once() {
	mut r := rig()
	players := ['a', 'b', 'c', 'd']
	r.world.add_game(SimGame{
		id:      9
		start:   t0.add(5 * time.minute)
		end:     t0.add(33 * time.minute)
		players: players
	})
	for i, p in players {
		r.follow(p, u64(i + 1))
	}
	r.run(t0.add(time.hour), 15 * time.second)
	assert r.world.calls['match'] == 1
	assert r.world.fetched == {
		'LA1_9': 1
	}
	// Each player's rank is read twice (when tracking starts and after the game), and each guild
	// hears about its player.
	assert r.world.calls['league'] == 8, 'a baseline and the game for each'
	assert r.queue.pending(notice_match)! == 4
}

fn test_match_job_is_idempotent_and_keeps_the_lp_before() {
	mut r := rig()
	r.world.add_game(SimGame{
		id:      3
		start:   t0.add(-40 * time.minute)
		end:     t0.add(-10 * time.minute)
		players: ['a']
	})
	r.follow('a', 1)
	r.snaps.record(store.LpSnapshot{
		puuid:    'a'
		queue:    'RANKED_SOLO_5x5'
		taken_at: t0.add(-time.hour)
		tier:     'GOLD'
		division: 'II'
		lp:       0
	})!
	job := store.Job{
		kind:    job_match
		payload: '{"match_id":"LA1_3"}'
	}
	r.engine.handle_match(job)!
	r.clock.t = r.clock.t.add(time.minute)
	r.engine.handle_match(job)! // a retry after a lost lease
	assert r.queue.pending(notice_match)! == 1, 'the notice is queued once'
	j, ok := r.queue.claim('t', [notice_match], time.minute)!
	assert ok
	n := decode_notice(j.payload)!
	assert n.guild_id == 1 && n.channel_id == 10 && n.puuid == 'a' && n.match_id == 'LA1_3'
	assert n.queue == 'RANKED_SOLO_5x5' && n.platform == 'la1'
	assert n.before.lp == 0 && n.after.lp == 20, 'one win: +20 LP'
}

fn test_unranked_games_read_no_rank() {
	mut r := rig()
	r.world.add_game(SimGame{
		id:      4
		start:   t0.add(-40 * time.minute)
		end:     t0.add(-10 * time.minute)
		queue:   450
		players: ['a']
	})
	r.follow('a', 1)
	r.engine.handle_match(store.Job{
		kind:    job_match
		payload: '{"match_id":"LA1_4"}'
	})!
	assert r.world.calls['league'] == 0
	_, ok := r.queue.claim('t', [notice_match], time.minute)!
	assert ok
}

fn test_a_failed_check_is_retried_later() {
	mut r := rig()
	r.follow('a', 1)
	r.world.fail = 1
	assert r.engine.poll_due()! == 1
	a := r.account('a')
	assert a.last_checked.unix() <= 0, 'nothing changed'
	assert a.next_check >= t0.add(Policy{}.retry_every)
	assert a.next_check <= t0.add(Policy{}.retry_every * 6 / 5)
}

fn test_slowdown_stretches_intervals() {
	mut r := rig()
	r.engine = new_engine(r.registry, r.snaps, r.queue, r.world,
		now:      fn [r] () time.Time {
			return r.clock.t
		}
		slowdown: fn () f64 {
			return 2.0
		}
	)
	r.follow('a', 1)
	r.engine.poll_due()!
	next := r.account('a').next_check
	assert next >= t0.add(2 * Policy{}.active_every) && next <= t0.add(2 * Policy{}.active_every * 6 / 5)
}

// The call budget per 1000 tracked accounts (#42): see docs/tracking.md.
fn test_simulated_budget_per_1000_accounts() {
	r := simulate()!
	println(r.table())
	println('calls: ${r.calls}, games ${r.games}, found ${r.matches_found}, notices ${r.notices}/${r.expected_notice}, idle ${r.idle_cost():.3f}/h, latency p50 ${r.p50_latency.minutes()} p95 ${r.p95_latency.minutes()} min, returning p95 ${r.returning_p95.minutes()} max ${r.returning_max.minutes()} min')
	assert r.duplicates == 0, 'no match is fetched twice'
	assert r.matches_found == r.games, 'every game was found'
	assert r.notices == r.expected_notice, 'every follower heard of every game once'
	assert r.idle_cost() < 0.6, 'an account that does not play costs almost nothing'
	assert r.p95_latency < 5 * time.minute
	// Far under a production key's 500 calls per 10 s per routing value.
	assert r.peak_platform < 100 && r.peak_region < 100
}
