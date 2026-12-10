module riot

import json2
import math
import net.urllib
import config
import obs
import store
import sync
import time

// Endpoint is one Riot method: its name for rate limits and metrics, and how long its answers
// are cached (#18). The TTLs are documented in docs/riot.md.
pub struct Endpoint {
pub:
	name       string        // account-v1.by-riot-id
	template   string        // the path as Riot documents it, for the contract watcher (#23)
	ttl        time.Duration // how long a 200 is reused
	negative   time.Duration // how long a 404 is reused
	idempotent bool = true
}

pub const ep_account_by_riot_id = Endpoint{'account-v1.by-riot-id', '/riot/account/v1/accounts/by-riot-id/{gameName}/{tagLine}', time.hour, 2 * time.minute, true}
pub const ep_account_by_puuid = Endpoint{'account-v1.by-puuid', '/riot/account/v1/accounts/by-puuid/{puuid}', time.hour, 2 * time.minute, true}
pub const ep_summoner = Endpoint{'summoner-v4.by-puuid', '/lol/summoner/v4/summoners/by-puuid/{encryptedPUUID}', 10 * time.minute, 2 * time.minute, true}
pub const ep_league = Endpoint{'league-v4.entries-by-puuid', '/lol/league/v4/entries/by-puuid/{encryptedPUUID}', 2 * time.minute, 2 * time.minute, true}
pub const ep_mastery_all = Endpoint{'champion-mastery-v4.all', '/lol/champion-mastery/v4/champion-masteries/by-puuid/{encryptedPUUID}', 30 * time.minute, 5 * time.minute, true}
pub const ep_mastery_top = Endpoint{'champion-mastery-v4.top', '/lol/champion-mastery/v4/champion-masteries/by-puuid/{encryptedPUUID}/top', 30 * time.minute, 5 * time.minute, true}
pub const ep_mastery_champion = Endpoint{'champion-mastery-v4.by-champion', '/lol/champion-mastery/v4/champion-masteries/by-puuid/{encryptedPUUID}/by-champion/{championId}', 30 * time.minute, 5 * time.minute, true}
pub const ep_mastery_score = Endpoint{'champion-mastery-v4.score', '/lol/champion-mastery/v4/scores/by-puuid/{encryptedPUUID}', 30 * time.minute, 5 * time.minute, true}
pub const ep_match_ids = Endpoint{'match-v5.ids', '/lol/match/v5/matches/by-puuid/{puuid}/ids', time.minute, time.minute, true}
pub const ep_match = Endpoint{'match-v5.match', '/lol/match/v5/matches/{matchId}', 24 * time.hour, 10 * time.minute, true}
pub const ep_timeline = Endpoint{'match-v5.timeline', '/lol/match/v5/matches/{matchId}/timeline', 6 * time.hour, 10 * time.minute, true}
pub const ep_active_game = Endpoint{'spectator-v5.active-game', '/lol/spectator/v5/active-games/by-summoner/{encryptedPUUID}', 30 * time.second, 30 * time.second, true}
pub const ep_rotation = Endpoint{'champion-v3.rotation', '/lol/platform/v3/champion-rotations', 6 * time.hour, time.minute, true}
pub const ep_status = Endpoint{'lol-status-v4.platform', '/lol/status/v4/platform-data', 2 * time.minute, time.minute, true}
// The ladder, for the statistics crawler's seeds (#54).
pub const ep_league_page = Endpoint{'league-v4.entries', '/lol/league/v4/entries/{queue}/{tier}/{division}', 30 * time.minute, time.minute, true}
pub const ep_league_challenger = Endpoint{'league-v4.challenger', '/lol/league/v4/challengerleagues/by-queue/{queue}', 30 * time.minute, time.minute, true}
pub const ep_league_grandmaster = Endpoint{'league-v4.grandmaster', '/lol/league/v4/grandmasterleagues/by-queue/{queue}', 30 * time.minute, time.minute, true}
pub const ep_league_master = Endpoint{'league-v4.master', '/lol/league/v4/masterleagues/by-queue/{queue}', 30 * time.minute, time.minute, true}

// endpoints lists every method Atreus calls; tools/riot_contract checks them against Riot.
pub const endpoints = [ep_account_by_riot_id, ep_account_by_puuid, ep_summoner, ep_league,
	ep_mastery_all, ep_mastery_top, ep_mastery_champion, ep_mastery_score, ep_match_ids, ep_match,
	ep_timeline, ep_active_game, ep_rotation, ep_status, ep_league_page, ep_league_challenger,
	ep_league_grandmaster, ep_league_master]

@[params]
pub struct ClientOptions {
pub:
	key     fn () string @[required] // the API key, read on every call so rotation applies at once
	log     &obs.Logger  = obs.memory_logger()
	metrics &obs.Metrics = obs.new_metrics()
	// base_url maps a host such as 'americas.api.riotgames.com' to the URL to call; the fake
	// server (#21) replaces it.
	base_url fn (host string) string = fn (host string) string {
		return 'https://${host}'
	}
	timeout  time.Duration = 10 * time.second
	attempts int           = 3
	max_wait time.Duration = 10 * time.second // longest wait for a rate limit slot
	backoff  time.Duration = 250 * time.millisecond
	breaker  Breaker
	// class is who this client's calls are for (#60): the bot's commands are interactive; the
	// worker makes one client per background class over the same limiter.
	class        Class
	cache_prefix string = 'atreus:riot'
	// keep stores answers in the response cache. The statistics crawler (#54) reads it but does
	// not fill it: thousands of matches an hour that no command will ask for.
	keep bool = true
}

struct Flight {
mut:
	wg   &sync.WaitGroup = sync.new_waitgroup()
	body string
	err  IError = none
	ok   bool
}

// Client calls Riot. Every call takes a rate limit slot (#17), goes through the response cache
// with request coalescing (#18), and retries and breaks per region (#19). It is safe to use from
// several threads.
@[heap]
pub struct Client {
	ClientOptions
mut:
	transport Transport
	limiter   Limiter
	kv        store.Kv // response cache, in-flight locks and the breakers
	breaker   Breaker
	flights   map[string]&Flight
	flight_mu &sync.Mutex = sync.new_mutex()
}

// new_client builds a client; `kv` holds the cache, the in-flight locks and the breakers.
pub fn new_client(transport Transport, limiter Limiter, kv store.Kv, o ClientOptions) &Client {
	mut b := o.breaker
	b.kv = kv
	return &Client{
		ClientOptions: o
		transport:     transport
		limiter:       limiter
		kv:            kv
		breaker:       b
	}
}

// with_class is a client for another class (#60) over the same limiter, cache and breakers.
pub fn (c &Client) with_class(class Class) &Client {
	return new_client(c.transport, c.limiter, c.kv, ClientOptions{
		...c.ClientOptions
		class: class
	})
}

// passing is a client that reads the response cache but stores nothing in it.
pub fn (c &Client) passing() &Client {
	return new_client(c.transport, c.limiter, c.kv, ClientOptions{
		...c.ClientOptions
		keep: false
	})
}

// usage is how full the fullest application window of a routing value is, 0..1: what the
// tracking budget guard (#52) reads.
pub fn (c &Client) usage(routing string) !f64 {
	mut l := c.limiter
	return l.usage(routing)!
}

fn esc(s string) string {
	return urllib.path_escape(s)
}

// get_raw returns the body of a GET to `path` on `host`, from the cache when it can.
pub fn (mut c Client) get_raw(host string, region string, ep Endpoint, path string) !string {
	key := '${c.cache_prefix}:c:${region}:${path}'
	if body := c.cached(key, region, ep) {
		return body
	} else {
		if is_not_found(err) {
			return err // a cached 404
		}
	}
	// One call per key in this process: the others wait for its answer.
	c.flight_mu.lock()
	if f := c.flights[key] {
		c.flight_mu.unlock()
		f.wg.wait()
		c.count_cache(ep, 'coalesced')
		if f.ok {
			return f.body
		}
		return f.err
	}
	mut f := &Flight{}
	f.wg.add(1)
	c.flights[key] = f
	c.flight_mu.unlock()
	defer {
		c.flight_mu.lock()
		c.flights.delete(key)
		c.flight_mu.unlock()
		f.wg.done()
	}
	body := c.fetch_shared(key, host, region, ep, path) or {
		f.err = err
		return err
	}
	f.body = body
	f.ok = true
	return body
}

// get_fresh_raw skips the cache and the coalescing: for checks that must see Riot's state now,
// such as the /link icon challenge (#25). The answer still refreshes the cache.
pub fn (mut c Client) get_fresh_raw(host string, region string, ep Endpoint, path string) !string {
	mut kv := c.kv
	key := '${c.cache_prefix}:c:${region}:${path}'
	c.count_cache(ep, 'bypass')
	body := c.fetch(host, region, ep, path) or {
		if is_not_found(err) && ep.negative > 0 {
			kv.set(key, '\0', ep.negative) or {}
		}
		return err
	}
	if ep.ttl > 0 {
		kv.set(key, body, ep.ttl) or {}
	}
	return body
}

// forget drops cached answers of `ep` at `path`, such as a player's after /privacy (#28).
fn (mut c Client) forget(region string, path string) {
	mut kv := c.kv
	kv.del('${c.cache_prefix}:c:${region}:${path}') or {}
}

// cached reads the response cache. A 404 is cached as a NUL byte.
fn (mut c Client) cached(key string, region string, ep Endpoint) !string {
	mut kv := c.kv
	got := kv.get(key) or { return error('cache down') }
	if !got.found {
		return error('miss')
	}
	c.count_cache(ep, 'hit')
	if got.value == '\0' {
		return RiotError{
			kind:   .not_found
			status: 404
			region: region
			method: ep.name
		}
	}
	return got.value
}

// fetch_shared coalesces across processes: the first one to take the lock calls Riot; the others
// wait a little for its answer to land in the cache.
fn (mut c Client) fetch_shared(key string, host string, region string, ep Endpoint, path string) !string {
	mut kv := c.kv
	lock_key := '${c.cache_prefix}:lock_key:${region}:${path}'
	mine := kv.set_nx(lock_key, '1', c.timeout) or { true }
	if !mine {
		for _ in 0 .. 60 {
			time.sleep(50 * time.millisecond)
			if body := c.cached(key, region, ep) {
				return body
			} else {
				if is_not_found(err) {
					return err
				}
			}
		}
	}
	defer {
		if mine {
			kv.del(lock_key) or {}
		}
	}
	c.count_cache(ep, 'miss')
	body := c.fetch(host, region, ep, path) or {
		if is_not_found(err) && ep.negative > 0 {
			kv.set(key, '\0', ep.negative) or {}
		}
		return err
	}
	if ep.ttl > 0 && c.keep {
		kv.set(key, body, ep.ttl) or {}
	}
	return body
}

// fetch calls Riot, waiting for rate limit slots and retrying what can be retried.
fn (mut c Client) fetch(host string, region string, ep Endpoint, path string) !string {
	url := c.base_url(host) + path
	mut last := RiotError{
		kind:   .unavailable
		region: region
		method: ep.name
	}
	for attempt in 1 .. c.attempts + 1 {
		state, open_for := c.breaker.state(region)
		if state == .open {
			c.metrics.inc('riot_breaker_rejections_total', 'Calls refused by an open breaker',
				{
					'region': region
				}, 1)
			return RiotError{
				kind:        .unavailable
				region:      region
				method:      ep.name
				retry_after: open_for
				detail:      'circuit open'
			}
		}
		take_class(mut c.limiter, region, ep.name, c.class, c.max_wait)!
		start := time.now()
		resp := c.transport.get(url, {
			'X-Riot-Token': c.key()
			'Accept':       'application/json'
		}, c.timeout) or {
			c.observe(region, ep, 0, start)
			c.breaker.failure(region, state)
			last = RiotError{
				kind:   .unavailable
				region: region
				method: ep.name
				detail: config.redact(err.msg())
			}
			c.backoff_sleep(attempt)
			continue
		}
		c.observe(region, ep, resp.status, start)
		if limits := resp.headers['x-method-rate-limit'] {
			c.limiter.learn(region, ep.name, parse_limits(limits) or { [] }) or {}
		}
		if limits := resp.headers['x-app-rate-limit'] {
			c.limiter.learn_app(region, parse_limits(limits) or { [] }) or {}
		}
		kind := kind_of(resp.status) or {
			c.breaker.success(region, state)
			return resp.body
		}
		last = RiotError{
			kind:   kind
			status: resp.status
			region: region
			method: ep.name
		}
		match kind {
			.rate_limited {
				wait := retry_after(resp)
				// Application limits stop the whole region; method and service limits only
				// that method (#17).
				scope := if resp.headers['x-rate-limit-type'] or { '' } == 'application' {
					''
				} else {
					ep.name
				}
				c.limiter.pause(region, scope, wait) or {}
				c.log.warn('riot 429', {
					'region':  json2.Any(region)
					'method':  json2.Any(ep.name)
					'type':    json2.Any(resp.headers['x-rate-limit-type'] or { 'service' })
					'wait_ms': json2.Any(wait.milliseconds())
				})
				last = RiotError{
					...last
					retry_after: wait
				}
				continue
			}
			.unavailable {
				c.breaker.failure(region, state)
				if ep.idempotent && attempt < c.attempts {
					c.backoff_sleep(attempt)
					continue
				}
				return last
			}
			.unauthorized, .forbidden {
				c.log.error('riot rejected the API key', {
					'region': json2.Any(region)
					'status': json2.Any(resp.status)
				})
				return last
			}
			else {
				c.breaker.success(region, state)
				return last
			}
		}
	}
	return last
}

// retry_after reads Retry-After (seconds); Riot leaves it out for service limits.
fn retry_after(resp Response) time.Duration {
	s := resp.headers['retry-after'] or { '' }
	n := s.int()
	return if n > 0 { n * time.second } else { time.second }
}

// backoff_sleep waits before a retry: exponential with full jitter, at most 4 s.
fn (c &Client) backoff_sleep(attempt int) {
	if attempt >= c.attempts {
		return
	}
	cap := math.min(c.backoff.milliseconds() * (i64(1) << attempt), 4000)
	time.sleep(obs.random_between(cap / 4, cap + 1) * time.millisecond)
}

fn (c &Client) observe(region string, ep Endpoint, status int, start time.Time) {
	mut m := c.metrics
	m.inc('riot_requests_total', 'Requests sent to Riot', {
		'region': region
		'method': ep.name
		'status': status.str()
	}, 1)
	m.since('riot_request_seconds', 'Riot response time', {
		'method': ep.name
	}, start)
	// One trace line per call (#62), at debug level: LOG_LEVEL=debug turns them on.
	c.log.debug('riot call', {
		'region': json2.Any(region)
		'method': json2.Any(ep.name)
		'class':  json2.Any(c.class.str())
		'status': json2.Any(status)
		'ms':     json2.Any(time.since(start).milliseconds())
	})
}

fn (c &Client) count_cache(ep Endpoint, result string) {
	mut m := c.metrics
	m.inc('riot_cache_total', 'Riot cache lookups', {
		'method': ep.name
		'result': result
	}, 1)
}

// get is a free function rather than a method: with V's dead code elimination, generic method
// instances called only from another module were left out of the C output (V e427bdb).
// peek reads an answer only from the cache: none when it is not there, or was a 404. It never
// calls Riot, so it costs nothing against the rate limits.
fn peek[T](mut c Client, region string, ep Endpoint, path string) ?T {
	body := c.cached('${c.cache_prefix}:c:${region}:${path}', region, ep) or { return none }
	return decode[T](body, ep) or { return none }
}

fn get[T](mut c Client, host string, region string, ep Endpoint, path string) !T {
	return decode[T](c.get_raw(host, region, ep, path)!, ep)
}

fn decode[T](body string, ep Endpoint) !T {
	return json2.decode[T](body) or {
		return error('riot ${ep.name}: unexpected response: ${err.msg()}')
	}
}
