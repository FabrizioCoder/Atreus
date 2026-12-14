module riot

import obs
import os
import riot.fake
import store
import sync
import time

const fixtures = os.join_path(os.dir(@FILE), 'fake', 'fixtures')

struct Setup {
mut:
	server  &fake.Server
	client  &Client
	limiter &MemoryLimiter
	metrics &obs.Metrics
}

fn setup(o ClientOptions) Setup {
	mut server := fake.start(fixtures) or { panic(err) }
	limiter := new_memory_limiter([Limit{100, time.second}])
	metrics := obs.new_metrics()
	client := new_client(HttpTransport{}, limiter, store.new_memory_kv(), ClientOptions{
		...o
		base_url: server.base_url()
		metrics:  metrics
	})
	return Setup{
		server:  server
		client:  client
		limiter: limiter
		metrics: metrics
	}
}

fn opts() ClientOptions {
	return ClientOptions{
		key:     fn () string {
			return 'RGAPI-test' // gitleaks:allow (fake)
		}
		backoff: 10 * time.millisecond
		breaker: Breaker{
			threshold: 3
			cooldown:  300 * time.millisecond
		}
	}
}

// recorded is the account the fixtures were recorded from (tools/riot_record).
fn recorded(mut c Client) !Account {
	dir := os.join_path(fixtures, 'asia', 'riot', 'account', 'v1', 'accounts', 'by-riot-id')
	name := os.ls(dir)![0]
	tag := os.ls(os.join_path(dir, name))![0].all_before('.json')
	return c.account_by_riot_id(.kr, name, tag)
}

fn test_every_endpoint_decodes_its_fixture() ! {
	mut s := setup(opts())
	defer {
		s.server.close()
	}
	mut c := s.client
	acc := recorded(mut c)!
	assert acc.puuid.starts_with('fake-puuid-')
	assert acc.tag_line == 'FAKE'
	assert c.account_by_puuid(.kr, acc.puuid)!.game_name == acc.game_name
	assert c.summoner(.kr, acc.puuid)!.summoner_level > 0
	c.league_entries(.kr, acc.puuid)!
	top := c.mastery_top(.kr, acc.puuid, 10)!
	assert top.len > 0 && top[0].champion_points > 0
	assert c.mastery_champion(.kr, acc.puuid, top[0].champion_id)!.champion_id == top[0].champion_id
	assert c.mastery_score(.kr, acc.puuid)! > 0
	ids := c.match_ids(.kr, acc.puuid, count: 2)!
	assert ids.len == 2 && ids[0].starts_with('KR_')
	m := c.match_by_id(ids[0])!
	assert m.info.participants.len >= 2
	assert m.metadata.participants.contains(acc.puuid), 'fixtures stay linked after scrubbing'
	assert m.info.patch().contains('.')
	me := m.info.participants.filter(it.puuid == acc.puuid)[0]
	assert me.champion_name != '' && me.riot_id_tagline == 'FAKE'
	tl := c.timeline(ids[0])!
	assert tl.info.frames.len > 1
	assert tl.info.frames.any(it.events.any(it.kind == 'CHAMPION_KILL'))
	_, playing := c.active_game(.kr, acc.puuid)!
	assert !playing || true
	rot := c.rotation(.kr)!
	assert rot.free_ids().len > 0
	st := c.status(.kr)!
	assert st.id != ''
}

fn test_errors_come_from_the_status_only() {
	assert kind_of(200) == none
	assert kind_of(404)? == .not_found
	assert kind_of(429)? == .rate_limited
	assert kind_of(503)? == .unavailable
	assert kind_of(403)? == .forbidden
	// A body that is not JSON does not change anything.
	mut c := new_client(FuncTransport{
		f: fn (url string, h map[string]string) !Response {
			return Response{
				status: 404
				body:   '<html>nope</html>'
			}
		}
	}, new_memory_limiter([]), store.new_memory_kv(), opts())
	c.summoner(.la1, 'p') or {
		assert is_not_found(err)
		assert !err.msg().contains('RGAPI'), 'the key never shows in errors'
		return
	}
	assert false
}

fn test_identical_concurrent_requests_make_one_call() ! {
	mut s := setup(opts())
	defer {
		s.server.close()
	}
	mut c := s.client
	acc := recorded(mut c)!
	s.server.slow(200 * time.millisecond)
	mut wg := sync.new_waitgroup()
	for _ in 0 .. 20 {
		wg.add(1)
		spawn fn [mut c, acc, mut wg] () {
			c.summoner(.kr, acc.puuid) or { panic(err) }
			wg.done()
		}()
	}
	wg.wait()
	assert s.server.calls('/kr/lol/summoner') == 1
	c.summoner(.kr, acc.puuid)!
	assert s.server.calls('/kr/lol/summoner') == 1, 'then the cache answers'
}

fn test_not_found_is_cached_briefly() {
	mut s := setup(opts())
	defer {
		s.server.close()
	}
	mut c := s.client
	for _ in 0 .. 3 {
		c.account_by_riot_id(.la1, 'Nobody', 'NONE') or { assert is_not_found(err) }
	}
	assert s.server.calls('/americas/riot/account') == 1
}

fn test_server_errors_are_retried() ! {
	mut s := setup(opts())
	defer {
		s.server.close()
	}
	mut c := s.client
	acc := recorded(mut c)!
	s.server.fail(prefix: '/kr/lol/league', status: 503, times: 2)
	c.league_entries(.kr, acc.puuid)!
	assert s.server.calls('/kr/lol/league') == 3
	// A dropped connection counts as a server error too.
	s.server.fail(prefix: '/kr/lol/champion-mastery/v4/scores', status: 0, times: 1)
	c.mastery_score(.kr, acc.puuid)!
}

fn test_breaker_opens_and_closes() ! {
	mut s := setup(ClientOptions{
		...opts()
		attempts: 1
	})
	defer {
		s.server.close()
	}
	mut c := s.client
	acc := recorded(mut c)!
	s.server.fail(prefix: '/kr/', status: 500, times: -1)
	for _ in 0 .. 3 {
		c.mastery_top(.kr, acc.puuid, 3) or {}
	}
	state, left := c.breaker.state('kr')
	assert state == .open && left > 0
	before := s.server.calls('/kr/')
	c.summoner(.kr, acc.puuid) or {
		e := err as RiotError
		assert e.kind == .unavailable && e.retry_after > 0
	}
	assert s.server.calls('/kr/') == before, 'an open breaker sends nothing'
	// Other regions are not affected.
	c.account_by_puuid(.kr, acc.puuid)!
	// After the cooldown it lets calls through; a success closes it.
	s.server.clear()
	time.sleep(350 * time.millisecond)
	st2, _ := c.breaker.state('kr')
	assert st2 == .half_open
	c.summoner(.kr, acc.puuid)!
	st3, _ := c.breaker.state('kr')
	assert st3 == .closed
}

fn test_429_pauses_only_its_region() ! {
	mut s := setup(opts())
	defer {
		s.server.close()
	}
	mut c := s.client
	acc := recorded(mut c)!
	s.server.fail(
		prefix:  '/kr/lol/summoner'
		status:  429
		times:   1
		headers: {
			'Retry-After':       '1'
			'X-Rate-Limit-Type': 'application'
		}
	)
	start := time.now()
	c.summoner(.kr, acc.puuid)!
	assert time.since(start) >= 900 * time.millisecond, 'waited for Retry-After'
	// Meanwhile another region is free. The pause is longer than max_wait, so a call that has to
	// wait for it fails: no need to time them.
	s.limiter.pause('kr', '', time.minute)!
	c.account_by_puuid(.kr, acc.puuid)! // asia
	if _ := c.league_entries(.kr, acc.puuid) {
		assert false, 'kr is paused'
	} else {
		assert err is RiotError && err.kind == .rate_limited
	}
}

fn test_method_limits_are_learned_from_headers() ! {
	mut s := setup(opts())
	defer {
		s.server.close()
	}
	mut c := s.client
	acc := recorded(mut c)!
	s.server.header('X-Method-Rate-Limit', '2000:60')
	c.summoner(.kr, acc.puuid)!
	limits := s.limiter.methods['kr:${ep_summoner.name}'] or { []Limit{} }
	assert limits.len == 1 && limits[0].count == 2000
}

fn test_the_key_is_read_on_every_call() ! {
	mut keys := &Box[[]string]{}
	mut n := &Box[int]{}
	mut c := new_client(FuncTransport{
		f: fn [mut keys] (url string, h map[string]string) !Response {
			keys.v << h['X-Riot-Token'] or { '' }
			return Response{
				status: 200
				body:   '{"puuid":"p"}'
			}
		}
	}, new_memory_limiter([]), store.new_memory_kv(), ClientOptions{
		...opts()
		key: fn [mut n] () string {
			n.v++
			return 'key-${n.v}'
		}
	})
	c.summoner(.la1, 'a')!
	c.summoner(.la1, 'b')!
	assert keys.v == ['key-1', 'key-2'], 'a rotated key applies to the next call'
}

@[heap]
struct Box[T] {
mut:
	v T
}

// /link must see the icon the player has now, not a cached one (#25).
fn test_fresh_summoner_skips_the_cache() ! {
	mut s := setup(opts())
	defer {
		s.server.close()
	}
	mut c := s.client
	acc := recorded(mut c)!
	before := c.summoner(.kr, acc.puuid)!
	s.server.fail(fake.Fault{
		prefix: '/kr/lol/summoner'
		status: 200
		times:  -1
		body:   '{"puuid":"${acc.puuid}","profileIconId":4242,"summonerLevel":1}'
	})
	assert c.summoner(.kr, acc.puuid)!.profile_icon_id == before.profile_icon_id, 'cached'
	assert c.summoner_fresh(.kr, acc.puuid)!.profile_icon_id == 4242
	assert c.summoner(.kr, acc.puuid)!.profile_icon_id == 4242, 'the fresh answer refreshes the cache'
}

// Deleting a user's data drops the player's cached answers (#28).
fn test_forget_player_drops_cached_answers() ! {
	mut s := setup(opts())
	defer {
		s.server.close()
	}
	mut c := s.client
	acc := recorded(mut c)!
	c.summoner(.kr, acc.puuid)!
	c.league_entries(.kr, acc.puuid)!
	c.forget_player(.kr, acc.puuid, acc.game_name, acc.tag_line)
	c.summoner(.kr, acc.puuid)!
	c.league_entries(.kr, acc.puuid)!
	recorded(mut c)!
	assert s.server.calls('/kr/lol/summoner') == 2
	assert s.server.calls('/kr/lol/league') == 2
	assert s.server.calls('/asia/riot/account/v1/accounts/by-riot-id') == 2
}

// The statistics crawler (#54) reads the response cache but leaves nothing in it, and reads the
// ladder for its seeds.
fn test_passing_client_and_ladders() ! {
	mut s := setup(opts())
	defer {
		s.server.close()
	}
	mut c := s.client
	acc := recorded(mut c)!
	ids := c.match_ids(.kr, acc.puuid, count: 2)!
	path := '/asia/lol/match/v5/matches/${ids[0]}'
	mut crawler := c.passing()
	crawler.match_by_id(ids[0])!
	crawler.match_by_id(ids[0])!
	assert s.server.calls(path) == 2, 'nothing kept'
	c.match_by_id(ids[0])!
	crawler.match_by_id(ids[0])!
	assert s.server.calls(path) == 3, 'what others kept is still read'
	s.server.fail(fake.Fault{
		prefix: '/kr/lol/league/v4/entries/RANKED_SOLO_5x5/EMERALD'
		status: 200
		times:  -1
		body:   '[{"puuid":"p1","queueType":"RANKED_SOLO_5x5","tier":"EMERALD","rank":"II","leaguePoints":10,"wins":1,"losses":2}]'
	})
	page := c.league_page(.kr, 'EMERALD', 'II', 1)!
	assert page.len == 1 && page[0].puuid == 'p1' && page[0].tier == 'EMERALD'
	s.server.fail(fake.Fault{
		prefix: '/kr/lol/league/v4/challengerleagues/by-queue/RANKED_SOLO_5x5'
		status: 200
		times:  -1
		body:   '{"tier":"CHALLENGER","entries":[{"puuid":"p2","leaguePoints":900,"rank":"I","wins":1,"losses":1}]}'
	})
	apex := c.apex_league(.kr, 'challenger')!
	assert apex.tier == 'CHALLENGER' && apex.entries.len == 1 && apex.entries[0].puuid == 'p2'
}

// matches_by_id reads matches side by side, keeps their order and skips the ones that fail (#63).
fn test_matches_by_id_in_parallel() ! {
	mut s := setup(opts())
	defer {
		s.server.close()
	}
	mut c := s.client
	acc := recorded(mut c)!
	ids := c.match_ids(.kr, acc.puuid, count: 2)!
	assert s.server.at_once() == 1, 'nothing ran side by side so far'
	s.server.slow(300 * time.millisecond)
	got, failed := c.matches_by_id([ids[1], 'KR_404', ids[0]], 3)
	assert failed == 1
	assert got.map(it.metadata.match_id) == [ids[1], ids[0]]
	// How many overlap, not how long they take: a busy machine makes any time limit fail.
	assert s.server.at_once() in [2, 3]
	none_read, none_failed := c.matches_by_id([], 4)
	assert none_read.len == 0 && none_failed == 0
}

// Riot compresses when asked, which cuts a timeline to about a tenth; the body arrives decoded.
fn test_answers_are_asked_for_compressed() ! {
	mut s := setup(opts())
	defer {
		s.server.close()
	}
	mut t := HttpTransport{}
	base := s.server.base_url()
	resp := t.get(base('kr.api.riotgames.com') + '/lol/platform/v3/champion-rotations', {}, 5 * time.second)!
	assert resp.status == 200
	assert resp.headers['content-encoding'] == 'gzip'
	assert resp.body.starts_with('{'), resp.body#[..40]
}
