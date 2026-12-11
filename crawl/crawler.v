module crawl

import json2
import obs
import riot
import stats
import store
import sync
import time

// The statistics crawler (#54). It reads the Solo/Duo ladder of each platform for seeds, then,
// one seed at a time, the seed's recent ranked games, fetching only the matches not stored yet:
// a match is kept once, under its ID. Every call goes through the `crawler` class of the request
// budget (#60), which only gets what tracking and commands leave; when no slot comes the crawler
// backs off instead of retrying. It keeps a pace of its own too, a number of matches an hour per
// platform, and stops storing a patch once it holds `patch_cap` matches. See docs/stats.md.

// Source is what the crawler reads from Riot.
pub interface Source {
mut:
	ladder(platform string, tier string, division string, page int) ![]riot.LeagueEntry
	apex(platform string, tier string) ![]riot.LeagueEntry
	match_ids(platform string, puuid string, since time.Time, count int) ![]string
	game(id string) !riot.Match
	timeline(id string) !riot.Timeline
}

pub type KindsFn = fn (patch string) stats.ItemKinds

pub type NowFn = fn () time.Time

fn no_kinds(_ string) stats.ItemKinds {
	return stats.ItemKinds{}
}

@[params]
pub struct Options {
pub:
	matches_per_hour int           = 600 // per platform
	fetch_at_once    int           = 4   // matches of a seed fetched in parallel, each with its timeline
	patch_cap        int           = 150_000
	keep_patches     int           = 2
	timelines        bool          = true
	ids_per_seed     int           = 20
	recrawl          time.Duration = 12 * time.hour      // a seed is read again after this
	lookback         time.Duration = 7 * 24 * time.hour  // a new seed's games, at most this old
	reseed           time.Duration = 24 * time.hour      // the ladder is read again after this
	forget_after     time.Duration = 28 * 24 * time.hour // a seed the ladder stopped showing is deleted after this
	backoff          time.Duration = time.minute         // after a rate limit
	ladder_pages     int           = 1                   // per division
	// kinds sorts the items of a patch (`stats.item_kinds` over that patch's Data Dragon items).
	kinds   KindsFn      = no_kinds
	now     NowFn        = time.now
	log     &obs.Logger  = obs.memory_logger()
	metrics &obs.Metrics = obs.new_metrics()
}

// StepReport is what one seed gave.
pub struct StepReport {
pub mut:
	idle       bool // no seed was due
	yielded    bool // a rate limit: the crawler backs off
	ids        int
	known      int // already stored
	fetched    int
	took       time.Duration // how long the step ran; the pause leaves it out
	stored     int
	duplicates int // stored by another crawler meanwhile
	skipped    int // not a full ranked Solo/Duo game, or its patch is full
	failed     int
}

@[heap]
pub struct Crawler {
	Options
mut:
	stats  store.Stats
	source Source
	// One crawler serves every platform, one thread each: the maps below are shared.
	mu     &sync.Mutex = sync.new_mutex()
	dirty  map[string]bool // patches with new matches since the last aggregate
	full   map[string]bool // patches at their cap
	seeded map[string]time.Time
}

fn (mut c Crawler) is_full(patch string) bool {
	c.mu.lock()
	defer {
		c.mu.unlock()
	}
	return c.full[patch]
}

fn (mut c Crawler) stored(patch string, full bool) {
	c.mu.lock()
	defer {
		c.mu.unlock()
	}
	c.dirty[patch] = true
	if full {
		c.full[patch] = true
	}
}

fn (mut c Crawler) take_dirty() []string {
	c.mu.lock()
	defer {
		c.mu.unlock()
	}
	out := c.dirty.keys()
	c.dirty.clear()
	return out
}

fn (mut c Crawler) last_seeded(platform string) time.Time {
	c.mu.lock()
	defer {
		c.mu.unlock()
	}
	return c.seeded[platform] or { time.Time{} }
}

pub fn new_crawler(st store.Stats, source Source, o Options) &Crawler {
	return &Crawler{
		Options: o
		stats:   st
		source:  source
	}
}

const divided = ['IRON', 'BRONZE', 'SILVER', 'GOLD', 'PLATINUM', 'EMERALD', 'DIAMOND']
const divisions = ['I', 'II', 'III', 'IV']
const apex_tiers = ['MASTER', 'GRANDMASTER', 'CHALLENGER']

// seed reads the ladder of a platform: the first pages of every division and the apex leagues.
// It returns how many players were new. A rate limit ends it early; the next reseed goes on.
// After a complete read it deletes the players the ladder has not shown for `forget_after`; after
// a partial one nobody is deleted, since anyone could be on the pages left out.
pub fn (mut c Crawler) seed(platform string) !int {
	now := c.now()
	mut added := 0
	mut complete := true
	for tier in divided {
		for division in divisions {
			for page in 1 .. c.ladder_pages + 1 {
				entries := c.source.ladder(platform, tier, division, page) or {
					if riot.is_rate_limited(err) {
						return added
					}
					c.log.warn('crawl: ladder page failed', obs.err_fields(err))
					complete = false
					continue
				}
				added += c.add_entries(platform, tier, entries, now)!
			}
		}
	}
	for tier in apex_tiers {
		entries := c.source.apex(platform, tier) or {
			if riot.is_rate_limited(err) {
				return added
			}
			c.log.warn('crawl: apex league failed', obs.err_fields(err))
			complete = false
			continue
		}
		added += c.add_entries(platform, tier, entries, now)!
	}
	if complete {
		dropped := c.stats.drop_seeds(platform, now.add(-c.forget_after))!
		if dropped > 0 {
			c.log.info('crawl: old seeds dropped', {
				'platform': json2.Any(platform)
				'seeds':    json2.Any(dropped)
			})
		}
	}
	c.mu.lock()
	c.seeded[platform] = now
	c.mu.unlock()
	return added
}

fn (mut c Crawler) add_entries(platform string, tier string, entries []riot.LeagueEntry, now time.Time) !int {
	t := store.stat_tier(tier)
	seeds := entries.filter(it.puuid != '').map(store.StatSeed{
		puuid:      it.puuid
		platform:   platform
		tier:       t
		next_crawl: now
	})
	if seeds.len == 0 {
		return 0
	}
	return c.stats.add_seeds(seeds, now)!
}

// step crawls the next due seed of a platform.
pub fn (mut c Crawler) step(platform string) !StepReport {
	started := time.now()
	now := c.now()
	seeds := c.stats.due_seeds(platform, now, 1, now.add(c.recrawl))!
	if seeds.len == 0 {
		return StepReport{
			idle: true
		}
	}
	seed := seeds[0]
	since := if seed.last_match.unix() > 0 { seed.last_match } else { now.add(-c.lookback) }
	mut r := StepReport{}
	ids := c.source.match_ids(platform, seed.puuid, since, c.ids_per_seed) or {
		if riot.is_rate_limited(err) {
			c.stats.crawled(seed.puuid, seed.last_match, now.add(c.backoff))!
			r.yielded = true
			c.count(platform, r)
			return r
		}
		c.stats.crawled(seed.puuid, seed.last_match, now.add(c.recrawl))!
		return err
	}
	fresh := c.stats.unknown(ids)!
	r.ids = ids.len
	r.known = ids.len - fresh.len
	mut newest := seed.last_match
	n := if c.fetch_at_once < 1 { 1 } else { c.fetch_at_once }
	mut next := 0
	batches: for next < fresh.len {
		ids_now := fresh[next..if next + n < fresh.len { next + n } else { fresh.len }]
		next += ids_now.len
		// Fetched together, handled in order: after a rate limit nothing later is stored.
		for f in c.fetch_all(ids_now) {
			if f.limited {
				r.yielded = true
				break batches
			}
			m := f.game or {
				r.failed++
				continue
			}
			r.fetched++
			end := time.unix_milli(m.info.game_end_timestamp)
			if end > newest {
				newest = end
			}
			patch := m.info.patch()
			if c.is_full(patch) {
				r.skipped++
				continue
			}
			if f.timeline_limited {
				r.yielded = true
			}
			g := stats.stat_game(m, f.timeline, c.kinds(patch), seed.tier) or {
				r.skipped++
				if r.yielded {
					break batches
				}
				continue
			}
			if c.stats.save(g.game, g.players)! {
				r.stored++
				full := c.stats.patch_matches(patch)! >= c.patch_cap
				c.stored(patch, full)
				if full {
					c.log.info('crawl: patch full', {
						'patch': json2.Any(patch)
						'cap':   json2.Any(c.patch_cap)
					})
				}
			} else {
				r.duplicates++
			}
			if r.yielded {
				break batches
			}
		}
	}
	// A seed that yielded is read again soon, from where it started: the IDs it stored are
	// known by then and skipped.
	if r.yielded {
		c.stats.crawled(seed.puuid, seed.last_match, now.add(c.backoff))!
	} else {
		c.stats.crawled(seed.puuid, newest, now.add(c.recrawl))!
	}
	c.count(platform, r)
	r.took = time.since(started)
	return r
}

// Fetched is one match a step fetched, with its timeline when it needs one.
struct Fetched {
	game             ?riot.Match
	timeline         ?riot.Timeline
	limited          bool // the match answered 429
	timeline_limited bool // the timeline answered 429: the match is kept without it
}

// fetch_all fetches matches in parallel, one thread each, and returns them in the order of `ids`.
fn (mut c Crawler) fetch_all(ids []string) []Fetched {
	if ids.len == 1 {
		return [c.fetch_one(ids[0])]
	}
	mut threads := []thread Fetched{}
	for id in ids {
		threads << spawn c.fetch_one(id)
	}
	return threads.wait()
}

// fetch_one fetches a match, and its timeline when timelines are on, the game is ranked Solo/Duo
// and its patch is not full.
fn (mut c Crawler) fetch_one(id string) Fetched {
	m := c.source.game(id) or {
		return Fetched{
			limited: riot.is_rate_limited(err)
		}
	}
	if !c.timelines || m.info.queue_id != stats.stat_queue || c.is_full(m.info.patch()) {
		return Fetched{
			game: m
		}
	}
	tl := c.source.timeline(id) or {
		return Fetched{
			game:             m
			timeline_limited: riot.is_rate_limited(err)
		}
	}
	return Fetched{
		game:     m
		timeline: tl
	}
}

fn (mut c Crawler) count(platform string, r StepReport) {
	labels := {
		'platform': platform
	}
	mut m := c.metrics
	m.inc('crawl_matches_stored_total', 'Matches the statistics crawler stored', labels,
		r.stored)
	m.inc('crawl_matches_fetched_total', 'Matches the statistics crawler fetched', labels,
		r.fetched)
	m.inc('crawl_matches_known_total', 'Match IDs the crawler found already stored', labels,
		r.known)
	if r.yielded {
		m.inc('crawl_yields_total', 'Times the crawler backed off for higher priority traffic',
			labels, 1)
	}
}

// aggregate rebuilds the patches that got new matches, newest first, then keeps only the newest
// `keep_patches` patches. It returns the patches rebuilt.
pub fn (mut c Crawler) aggregate() ![]string {
	mut patches := c.take_dirty()
	sort_newest_first(mut patches)
	for i, p in patches {
		start := time.now()
		c.stats.aggregate(p) or {
			for q in patches[i..] {
				c.stored(q, false) // tried again next time
			}
			return err
		}
		c.log.info('crawl: aggregated', {
			'patch': json2.Any(p)
			'ms':    json2.Any(time.since(start).milliseconds())
		})
	}
	mut all := []string{}
	for t in c.stats.patches()! {
		if t.patch !in all {
			all << t.patch
		}
	}
	sort_newest_first(mut all)
	if all.len > c.keep_patches {
		dropped := c.stats.keep_patches(all[..c.keep_patches])!
		c.mu.lock()
		for p in all[c.keep_patches..] {
			c.full.delete(p)
		}
		c.mu.unlock()
		c.log.info('crawl: old patches dropped', {
			'matches': json2.Any(dropped)
		})
	}
	return patches
}

fn sort_newest_first(mut patches []string) {
	patches.sort_with_compare(fn (a &string, b &string) int {
		if store.patch_less(*b, *a) {
			return -1
		}
		if store.patch_less(*a, *b) {
			return 1
		}
		return 0
	})
}

// pause is how long to wait after a step: the pace of `matches_per_hour` for what it fetched,
// less the time the step took, so the pace holds however slow Riot answers; a minute when
// nothing was due, `backoff` after a rate limit.
pub fn (c &Crawler) pause(r StepReport) time.Duration {
	if r.yielded {
		return c.backoff
	}
	if r.idle {
		return time.minute
	}
	per := time.hour / i64(if c.matches_per_hour > 0 { c.matches_per_hour } else { 1 })
	left := per * i64(if r.fetched > 0 { r.fetched } else { 1 }) - r.took
	return if left > 0 { left } else { 0 }
}

// keep_crawling crawls one platform until `stop` closes, reading its ladder again every
// `reseed`.
pub fn (mut c Crawler) keep_crawling(platform string, stop chan bool) {
	for {
		if c.now() - c.last_seeded(platform) >= c.reseed {
			added := c.seed(platform) or {
				c.log.error('crawl: seeding failed', obs.err_fields(err))
				0
			}
			c.log.info('crawl: seeded', {
				'platform': json2.Any(platform)
				'new':      json2.Any(added)
			})
		}
		r := c.step(platform) or {
			c.log.warn('crawl: step failed', obs.err_fields(err))
			StepReport{
				idle: true
			}
		}
		select {
			_ := <-stop {
				return
			}
			c.pause(r) {
			}
		}
	}
}

// keep_aggregating rebuilds the patches with new matches every `every`, until `stop` closes.
pub fn (mut c Crawler) keep_aggregating(every time.Duration, stop chan bool) {
	for {
		select {
			_ := <-stop {
				return
			}
			every {
			}
		}
		c.aggregate() or { c.log.error('crawl: aggregate failed', obs.err_fields(err)) }
	}
}

// RiotSource reads Riot with the crawler's share of the budget, without filling the response
// cache.
pub struct RiotSource {
mut:
	client &riot.Client
}

pub fn new_riot_source(c &riot.Client) RiotSource {
	return RiotSource{
		client: c.with_class(.crawler).passing()
	}
}

fn platform_of(platform string) !riot.Platform {
	return riot.parse_platform(platform) or { return error('crawl: unknown platform ${platform}') }
}

pub fn (mut s RiotSource) ladder(platform string, tier string, division string, page int) ![]riot.LeagueEntry {
	return s.client.league_page(platform_of(platform)!, tier, division, page)!
}

pub fn (mut s RiotSource) apex(platform string, tier string) ![]riot.LeagueEntry {
	return s.client.apex_league(platform_of(platform)!, tier)!.entries
}

pub fn (mut s RiotSource) match_ids(platform string, puuid string, since time.Time, count int) ![]string {
	return s.client.match_ids(platform_of(platform)!, puuid,
		count:      count
		queue:      stats.stat_queue
		start_time: since.unix()
	)!
}

pub fn (mut s RiotSource) game(id string) !riot.Match {
	return s.client.match_by_id(id)!
}

pub fn (mut s RiotSource) timeline(id string) !riot.Timeline {
	return s.client.timeline(id)!
}
