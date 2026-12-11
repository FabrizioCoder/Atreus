module crawl

import json2
import os
import riot
import store
import sync
import time

const fixture = os.join_path(os.dir(os.dir(@FILE)), 'riot', 'fake', 'fixtures', 'asia', 'lol',
	'match', 'v5', 'matches', 'KR_1000000001.json')

@[heap]
struct Clock {
mut:
	t time.Time
}

@[heap]
struct FakeSource {
mut:
	base     riot.Match
	ladders  map[string][]riot.LeagueEntry // '<tier> <division>'
	ids      map[string][]string           // puuid → newest first
	versions map[string]string             // match ID → game version
	limited  map[string]bool               // match IDs that answer 429
	broken   string                        // '<tier> <division>' whose page fails
	fetched  []string
	since    map[string]time.Time
	delay    time.Duration // how long each match takes to answer
	mu       &sync.Mutex = sync.new_mutex() // the crawler fetches from several threads
}

fn (mut s FakeSource) ladder(_ string, tier string, division string, _ int) ![]riot.LeagueEntry {
	if s.broken == '${tier} ${division}' {
		return error('the page failed')
	}
	return s.ladders['${tier} ${division}'] or { []riot.LeagueEntry{} }
}

fn (mut s FakeSource) apex(_ string, tier string) ![]riot.LeagueEntry {
	return s.ladders[tier] or { []riot.LeagueEntry{} }
}

fn (mut s FakeSource) match_ids(_ string, puuid string, since time.Time, _ int) ![]string {
	s.since[puuid] = since
	return s.ids[puuid] or { []string{} }
}

fn (mut s FakeSource) game(id string) !riot.Match {
	if s.delay > 0 {
		time.sleep(s.delay)
	}
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	if s.limited[id] {
		return riot.RiotError{
			kind: .rate_limited
		}
	}
	s.fetched << id
	return riot.Match{
		metadata: riot.MatchMetadata{
			...s.base.metadata
			match_id: id
		}
		info:     riot.MatchInfo{
			...s.base.info
			game_version: s.versions[id] or { s.base.info.game_version }
		}
	}
}

fn (mut s FakeSource) timeline(_ string) !riot.Timeline {
	return error('no timeline in this test')
}

fn base_match() riot.Match {
	return json2.decode[riot.Match](os.read_file(fixture) or { panic(err) }) or { panic(err) }
}

fn entry(puuid string, tier string) riot.LeagueEntry {
	return riot.LeagueEntry{
		puuid: puuid
		tier:  tier
	}
}

fn setup(o Options) (&Crawler, &FakeSource, &store.MemoryStats, &Clock) {
	clock := &Clock{
		t: time.unix(1_800_000_000)
	}
	mut src := &FakeSource{
		base: base_match()
	}
	mut st := store.new_memory_stats()
	c := new_crawler(st, src, Options{
		...o
		now: fn [clock] () time.Time {
			return clock.t
		}
	})
	return c, src, st, clock
}

fn test_seed_reads_every_division_once() {
	mut c, mut src, _, _ := setup()
	src.ladders['GOLD I'] = [entry('a', 'GOLD'), entry('b', 'GOLD'), entry('', 'GOLD')]
	src.ladders['DIAMOND IV'] = [entry('c', 'DIAMOND')]
	src.ladders['MASTER'] = [entry('d', 'MASTER'), entry('a', 'MASTER')]
	assert c.seed('kr')! == 4 // 'a' twice, the empty PUUID skipped
	assert c.seed('kr')! == 0
}

fn test_players_who_left_the_ladder_are_forgotten() {
	mut c, mut src, mut st, mut clock := setup()
	src.ladders['GOLD I'] = [entry('stays', 'GOLD'), entry('leaves', 'GOLD')]
	assert c.seed('kr')! == 2
	src.ladders['GOLD I'] = [entry('stays', 'GOLD')]
	clock.t = clock.t.add(c.forget_after)
	c.seed('kr')!
	far := clock.t.add(time.hour)
	assert st.due_seeds('kr', far, 9, clock.t)!.len == 2, 'not yet past the time'
	// A page that fails: its players were not seen, so nobody is dropped.
	clock.t = clock.t.add(time.second)
	src.broken = 'DIAMOND I'
	c.seed('kr')!
	assert st.due_seeds('kr', far, 9, clock.t)!.len == 2
	src.broken = ''
	c.seed('kr')!
	assert st.due_seeds('kr', far, 9, clock.t)!.map(it.puuid) == ['stays']
}

fn test_step_stores_a_match_once() {
	mut c, mut src, mut st, mut clock := setup(timelines: false)
	src.ids['a'] = ['KR_1', 'KR_2']
	src.ids['b'] = ['KR_2', 'KR_3']
	c.add_entries('kr', 'GOLD', [entry('a', 'GOLD'), entry('b', 'GOLD')], clock.t)!
	first := c.step('kr')!
	second := c.step('kr')!
	assert first.stored + second.stored == 3
	assert first.known + second.known == 1
	assert src.fetched.len == 3 // KR_2 is fetched once, by whoever came first
	assert st.patch_matches('16.20')! == 3
	idle := c.step('kr')!
	assert idle.idle
	assert c.pause(idle) == time.minute
	// After `recrawl` a seed is read again from its newest game.
	clock.t = clock.t.add(c.recrawl)
	for _ in 0 .. 2 {
		again := c.step('kr')!
		assert again.ids == 2 && again.known == 2 && again.stored == 0
	}
	newest := src.base.info.game_end_timestamp
	assert src.since.values().all(it.unix_milli() == newest)
}

fn test_a_rate_limit_backs_off() {
	mut c, mut src, mut st, mut clock := setup(timelines: false, fetch_at_once: 1)
	src.ids['a'] = ['KR_1', 'KR_2', 'KR_3']
	src.limited['KR_2'] = true
	c.add_entries('kr', 'GOLD', [entry('a', 'GOLD')], clock.t)!
	r := c.step('kr')!
	assert r.yielded
	assert r.stored == 1
	assert src.fetched == ['KR_1'] // nothing after the 429
	assert c.pause(r) == c.backoff
	assert c.metrics.value('crawl_yields_total', {
		'platform': 'kr'
	}) == 1
	// Not due again before the backoff, then read from the same place.
	assert c.step('kr')!.idle
	clock.t = clock.t.add(c.backoff)
	src.limited.delete('KR_2')
	again := c.step('kr')!
	assert !again.yielded
	assert again.known == 1 && again.stored == 2
	assert st.patch_matches('16.20')! == 3
}

fn test_a_full_patch_stops_storing() {
	mut c, mut src, mut st, mut clock := setup(timelines: false, patch_cap: 2)
	src.ids['a'] = ['KR_1', 'KR_2', 'KR_3', 'KR_4']
	src.versions['KR_4'] = '16.21.1.1'
	c.add_entries('kr', 'GOLD', [entry('a', 'GOLD')], clock.t)!
	r := c.step('kr')!
	assert r.stored == 3 // two of 16.20, then the next patch
	assert r.skipped == 1
	assert st.patch_matches('16.20')! == 2
	assert st.patch_matches('16.21')! == 1
}

fn test_aggregate_keeps_the_newest_patches() {
	mut c, mut src, mut st, mut clock := setup(timelines: false, keep_patches: 2)
	src.ids['a'] = ['KR_1', 'KR_2', 'KR_3', 'KR_4']
	src.versions['KR_1'] = '16.9.1.1'
	src.versions['KR_2'] = '16.10.1.1'
	src.versions['KR_3'] = '16.10.1.1'
	src.versions['KR_4'] = '16.11.1.1'
	c.add_entries('kr', 'GOLD', [entry('a', 'GOLD')], clock.t)!
	c.step('kr')!
	assert c.aggregate()! == ['16.11', '16.10', '16.9']
	assert st.patch_matches('16.9')! == 0
	assert st.patch_matches('16.10')! == 2
	mut kept := []string{}
	for t in st.patches()! {
		if t.patch !in kept {
			kept << t.patch
		}
	}
	assert kept == ['16.11', '16.10']
	assert c.aggregate()! == [] // nothing new
}

fn test_pace() {
	c, _, _, _ := setup(matches_per_hour: 360)
	assert c.pause(StepReport{ fetched: 3 }) == 30 * time.second
	assert c.pause(StepReport{}) == 10 * time.second
	// The time the step took counts towards the pace, so slow answers do not slow it further.
	assert c.pause(StepReport{ fetched: 3, took: 20 * time.second }) == 10 * time.second
	assert c.pause(StepReport{ fetched: 3, took: 45 * time.second }) == 0
}

fn test_matches_are_fetched_in_parallel_and_kept_in_order() {
	mut c, mut src, mut st, mut clock := setup(timelines: false, fetch_at_once: 4)
	src.delay = 150 * time.millisecond
	src.ids['a'] = ['KR_1', 'KR_2', 'KR_3', 'KR_4', 'KR_5', 'KR_6', 'KR_7', 'KR_8']
	src.versions['KR_4'] = '16.21.1.1'
	c.add_entries('kr', 'GOLD', [entry('a', 'GOLD')], clock.t)!
	r := c.step('kr')!
	assert r.fetched == 8 && r.stored == 8
	assert r.took < 8 * src.delay, 'two rounds of four, not eight calls one after another: ${r.took}'
	assert st.patch_matches('16.20')! == 7
	assert st.patch_matches('16.21')! == 1
}

fn test_a_rate_limit_in_a_parallel_batch_stores_nothing_after_it() {
	mut c, mut src, mut st, mut clock := setup(timelines: false, fetch_at_once: 4)
	src.ids['a'] = ['KR_1', 'KR_2', 'KR_3', 'KR_4']
	src.limited['KR_2'] = true
	c.add_entries('kr', 'GOLD', [entry('a', 'GOLD')], clock.t)!
	r := c.step('kr')!
	assert r.yielded
	assert r.stored == 1 // KR_3 and KR_4 may have been fetched, but are read again later
	assert st.patch_matches('16.20')! == 1
	clock.t = clock.t.add(c.backoff)
	src.limited.delete('KR_2')
	again := c.step('kr')!
	assert again.known == 1 && again.stored == 3
}
