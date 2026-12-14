module tracking

import json2
import jobs
import obs
import riot
import store
import time

// The tracking engine (#42). One registry holds every tracked account, whatever the number of
// guilds that follow it, so an account costs one set of calls. Each account is polled in a tier:
//
//   in_game  the spectator API sees a game: checked every `in_game_every` until it ends;
//   ended    the game ended and its match is not listed yet: match IDs every `ended_every`;
//   active   a game in the last `active_for`: the spectator API every `active_every`;
//   dormant  no game for longer: match IDs and the spectator API, less often the longer the
//            account is idle.
//
// A new match becomes one `track.match` job keyed by its ID, so a match played by several
// tracked accounts is fetched once. That job records each tracked player's rank and fans the
// result out as one notice job per subscribed guild channel.

pub const job_match = 'track.match'
pub const notice_match = 'notify.match'
pub const notice_moment = 'notify.moment'

// Policy is how often each tier is checked.
pub struct Policy {
pub:
	in_game_every time.Duration = 3 * time.minute
	ended_every   time.Duration = time.minute
	ended_for     time.Duration = 20 * time.minute // then stop waiting for the match (remakes, customs)
	active_every  time.Duration = 4 * time.minute
	active_for    time.Duration = 3 * time.hour
	dormant_min   time.Duration = 15 * time.minute
	dormant_max   time.Duration = 6 * time.hour
	retry_every   time.Duration = 2 * time.minute  // after a failed check
	lease         time.Duration = 5 * time.minute  // a claimed account is one worker's for this long
	recent        int           = 5                // match IDs read per check
	match_delay   time.Duration = 30 * time.second // lets Riot update the rank before it is read
}

// dormant_every grows with idleness: 15 minutes for an account idle a few hours (a check falls
// inside any session), 30 minutes after a day, an hour after two, the six-hour cap after twelve.
pub fn (p Policy) dormant_every(idle time.Duration) time.Duration {
	every := idle / 48
	if every < p.dormant_min {
		return p.dormant_min
	}
	if every > p.dormant_max {
		return p.dormant_max
	}
	return every
}

// Source is what the engine asks Riot. RiotSource is the real one; the simulation scripts one.
pub interface Source {
mut:
	active_game(platform string, puuid string) !(LiveGame, bool)
	match_ids(platform string, puuid string, count int) ![]string
	match_by_id(id string) !riot.Match
	league_entries(platform string, puuid string) ![]riot.LeagueEntry
}

// LiveGame is what the spectator API says about a player's game. The registry keeps it for the
// live panel (#47), which so asks Riot nothing.
pub struct LiveGame {
pub:
	id       i64
	queue    int
	start    time.Time // zero while the game loads
	champion int
}

// RiotSource calls Riot through a client of the tracking class (#60).
pub struct RiotSource {
mut:
	client &riot.Client
}

pub fn new_riot_source(client &riot.Client) &RiotSource {
	return &RiotSource{
		client: client.with_class(.tracking)
	}
}

fn platform(s string) !riot.Platform {
	return riot.parse_platform(s) or { return error('unknown platform `${s}`') }
}

pub fn (mut s RiotSource) active_game(p string, puuid string) !(LiveGame, bool) {
	g, ok := s.client.active_game(platform(p)!, puuid)!
	if !ok {
		return LiveGame{}, false
	}
	mut champion := 0
	for player in g.participants {
		if player.puuid == puuid {
			champion = player.champion_id
		}
	}
	return LiveGame{
		id:       g.game_id
		queue:    g.game_queue_config_id
		start:    if g.game_start_time > 0 {
			time.unix_milli(g.game_start_time)
		} else {
			time.Time{}
		}
		champion: champion
	}, true
}

pub fn (mut s RiotSource) match_ids(p string, puuid string, count int) ![]string {
	return s.client.match_ids(platform(p)!, puuid, count: count)!
}

pub fn (mut s RiotSource) match_by_id(id string) !riot.Match {
	return s.client.match_by_id(id)!
}

pub fn (mut s RiotSource) league_entries(p string, puuid string) ![]riot.LeagueEntry {
	return s.client.league_entries(platform(p)!, puuid)!
}

// Standing is a ranked standing in a notice; an empty tier is unknown or unranked.
pub struct Standing {
pub:
	tier     string
	division string
	lp       int
	wins     int
	losses   int
}

fn standing_of(s store.LpSnapshot) Standing {
	return Standing{
		tier:     s.tier
		division: s.division
		lp:       s.lp
		wins:     s.wins
		losses:   s.losses
	}
}

// Notice is the payload of a notice job: one event for one guild channel.
pub struct Notice {
pub:
	kind       string // match
	guild_id   u64
	channel_id u64
	puuid      string
	platform   string
	match_id   string
	queue      string   // RANKED_SOLO_5x5, RANKED_FLEX_SR; '' for unranked games
	before     Standing // the last standing recorded before the game
	after      Standing // the standing read after it
}

pub fn decode_notice(payload string) !Notice {
	return json2.decode[Notice](payload)!
}

// MomentNotice is the payload of a moment job (#77): a match that players followed by one
// guild shared.
pub struct MomentNotice {
pub:
	guild_id u64
	match_id string
}

pub fn decode_moment(payload string) !MomentNotice {
	return json2.decode[MomentNotice](payload)!
}

struct MatchPayload {
	match_id string
}

// rank_queue is the ranked queue of a match queue ID; '' when it is not ranked.
pub fn rank_queue(queue_id int) string {
	return match queue_id {
		420 { 'RANKED_SOLO_5x5' }
		440 { 'RANKED_FLEX_SR' }
		else { '' }
	}
}

@[params]
pub struct EngineOptions {
pub:
	policy  Policy
	log     &obs.Logger     = obs.memory_logger()
	metrics &obs.Metrics    = obs.new_metrics()
	now     fn () time.Time = time.now
	// slowdown stretches the intervals of an account on a platform; the budget guard (#52)
	// raises it while that platform's or region's windows run full. 1 is the policy as written.
	slowdown fn (platform string) f64 = fn (platform string) f64 {
		return 1.0
	}
	batch    int = 200 // accounts claimed per round
	// matches keeps the games handled (#47, #48).
	matches store.Matches = store.new_memory_matches()
}

@[heap]
pub struct Engine {
	EngineOptions
mut:
	registry  store.Tracking
	snapshots store.Snapshots
	queue     store.Jobs
	source    Source
}

pub fn new_engine(registry store.Tracking, snapshots store.Snapshots, queue store.Jobs, source Source, o EngineOptions) &Engine {
	return &Engine{
		EngineOptions: o
		registry:      registry
		snapshots:     snapshots
		queue:         queue
		source:        source
	}
}

// after is when to check an account again: `d` from now, stretched by the slowdown, plus up to
// 20% of jitter so accounts that changed tier together do not stay in step.
fn (e &Engine) after(d time.Duration, puuid string, platform string) time.Time {
	now := e.now()
	k := e.slowdown(platform)
	mut h := u64(14695981039346656037)
	for c in '${puuid}@${now.unix()}'.bytes() {
		h = (h ^ u64(c)) * 1099511628211
	}
	jitter := 1.0 + f64(h % 1000) / 5000.0
	return now.add(time.Duration(i64(f64(d) * jitter * if k > 1 { k } else { 1.0 })))
}

// poll_due polls the accounts that are due and returns how many it polled.
pub fn (mut e Engine) poll_due() !int {
	mut reg := e.registry
	due := reg.claim_due(e.now(), e.batch, e.policy.lease)!
	for a in due {
		tier := a.tier
		next := e.poll(a) or {
			e.metrics.inc('tracking_polls_total', 'Tracked-account checks', {
				'tier':   tier
				'result': 'error'
			}, 1)
			e.log.warn('tracking check failed', {
				'tier':  json2.Any(tier)
				'error': json2.Any(err.msg())
			})
			reg.save(store.TrackedAccount{
				...a
				next_check: e.after(e.policy.retry_every, a.puuid, a.platform)
			})!
			continue
		}
		reg.save(next)!
		e.metrics.inc('tracking_polls_total', 'Tracked-account checks', {
			'tier':   tier
			'result': 'ok'
		}, 1)
	}
	return due.len
}

// poll checks one account and returns its next state. New matches become jobs.
pub fn (mut e Engine) poll(account store.TrackedAccount) !store.TrackedAccount {
	now := e.now()
	mut a := account
	p := e.policy
	if a.last_checked.unix() <= 0 {
		// First check: the newest match is the baseline, so old games are never announced, and
		// the ranked standing is recorded, so the first game tracked has its LP change.
		ids := e.source.match_ids(a.platform, a.puuid, 1)!
		a.last_match_id = if ids.len > 0 { ids[0] } else { '' }
		e.record_ranks(a.platform, a.puuid, '')!
		a.tier = store.tier_active
		a.active_at = now
		a.last_checked = now
		a.next_check = e.after(p.active_every, a.puuid, a.platform)
		return a
	}
	a.last_checked = now
	match a.tier {
		store.tier_in_game, store.tier_active {
			game, playing := e.source.active_game(a.platform, a.puuid)!
			if playing {
				a.tier = store.tier_in_game
				a = in_game(a, game)
				a.active_at = now
				a.next_check = e.after(p.in_game_every, a.puuid, a.platform)
			} else if a.tier == store.tier_in_game {
				a.tier = store.tier_ended
				a.next_check = e.after(p.ended_every, a.puuid, a.platform)
			} else if now - a.active_at > p.active_for {
				a.tier = store.tier_dormant
				a.next_check = e.after(p.dormant_every(now - a.active_at), a.puuid, a.platform)
			} else {
				a.next_check = e.after(p.active_every, a.puuid, a.platform)
			}
		}
		store.tier_ended {
			fresh := e.new_matches(mut a)!
			if fresh > 0 || now - a.active_at > p.ended_for {
				a.tier = store.tier_active
				a = in_game(a, LiveGame{})
				a.next_check = e.after(p.active_every, a.puuid, a.platform)
			} else {
				a.next_check = e.after(p.ended_every, a.puuid, a.platform)
			}
		}
		else {
			// Dormant: a game since the last check, or one in progress, means the player is
			// back. Both are asked: a check that falls in the middle of a session's first game
			// would otherwise wait a whole dormant interval while the session goes on.
			fresh := e.new_matches(mut a)!
			game, playing := e.source.active_game(a.platform, a.puuid)!
			if playing {
				a.tier = store.tier_in_game
				a = in_game(a, game)
				a.active_at = now
				a.next_check = e.after(p.in_game_every, a.puuid, a.platform)
			} else if fresh > 0 {
				a.tier = store.tier_active
				a.active_at = now
				a.next_check = e.after(p.active_every, a.puuid, a.platform)
			} else {
				a.tier = store.tier_dormant
				a.next_check = e.after(p.dormant_every(now - a.active_at), a.puuid, a.platform)
			}
		}
	}
	return a
}

// in_game records the game an account is in; an empty LiveGame clears it.
fn in_game(a store.TrackedAccount, g LiveGame) store.TrackedAccount {
	return store.TrackedAccount{
		...a
		game_id:       g.id
		game_queue:    g.queue
		game_champion: g.champion
		game_start:    g.start
	}
}

// new_matches reads the latest match IDs, queues a job for each one newer than the last seen
// (oldest first) and returns how many there were.
fn (mut e Engine) new_matches(mut a store.TrackedAccount) !int {
	ids := e.source.match_ids(a.platform, a.puuid, e.policy.recent)!
	mut fresh := []string{}
	for id in ids {
		if id == a.last_match_id {
			break
		}
		fresh << id
	}
	if ids.len > 0 {
		a.last_match_id = ids[0]
	}
	for i := fresh.len - 1; i >= 0; i-- {
		e.queue.enqueue(store.NewJob{
			kind:    job_match
			key:     '${job_match}:${fresh[i]}'
			payload: json2.encode(MatchPayload{
				match_id: fresh[i]
			})
			run_at:  e.now().add(e.policy.match_delay)
		})!
	}
	return fresh.len
}

// handle_match fetches a match once, records the rank of each tracked player in it, and queues
// one notice per subscribed guild channel, and one moment per guild that follows two or more of
// them (#77). Running it twice queues nothing new: every job is keyed by what it announces.
pub fn (mut e Engine) handle_match(job store.Job) ! {
	payload := json2.decode[MatchPayload](job.payload)!
	m := e.source.match_by_id(payload.match_id)!
	queue := rank_queue(m.info.queue_id)
	game_end := time.unix_milli(if m.info.game_end_timestamp > 0 {
		m.info.game_end_timestamp
	} else {
		m.info.game_start_timestamp + m.info.game_duration * 1000
	})
	platform_id := m.info.platform_id.to_lower()
	mut reg := e.registry
	tracked := reg.tracked_among(m.metadata.participants)!
	e.store_match(m, platform_id, tracked)!
	mut together := map[u64]map[string]bool{} // guild → the players it follows
	for puuid in tracked {
		mut before := Standing{}
		mut after := Standing{}
		if queue != '' {
			last, had := e.snapshots.latest_before(puuid, queue, game_end)!
			if had {
				before = standing_of(last)
			}
			after = e.record_ranks(platform_id, puuid, queue)!
		}
		for s in reg.subscriptions(puuid)! {
			together[s.guild_id][puuid] = true
			e.queue.enqueue(store.NewJob{
				kind:    notice_match
				key:     '${notice_match}:${s.guild_id}:${s.channel_id}:${m.metadata.match_id}:${puuid}'
				payload: json2.encode(Notice{
					kind:       'match'
					guild_id:   s.guild_id
					channel_id: s.channel_id
					puuid:      puuid
					platform:   platform_id
					match_id:   m.metadata.match_id
					queue:      queue
					before:     before
					after:      after
				})
			})!
		}
	}
	if m.info.remake() {
		return
	}
	// A match shared by players of one guild is one moment for it, after their own alerts.
	for guild_id, players in together {
		if players.len < 2 {
			continue
		}
		e.queue.enqueue(store.NewJob{
			kind:    notice_moment
			key:     '${notice_moment}:${guild_id}:${m.metadata.match_id}'
			payload: json2.encode(MomentNotice{
				guild_id: guild_id
				match_id: m.metadata.match_id
			})
		})!
	}
}

// store_match keeps the match and its tracked players' rows for the live panel and the recaps.
// A remake is not stored: it counts for nothing.
fn (mut e Engine) store_match(m riot.Match, platform_id string, tracked []string) ! {
	if m.info.remake() || tracked.len == 0 {
		return
	}
	mut rows := []store.PlayerGame{}
	for p in m.info.participants {
		if p.puuid in tracked {
			rows << store.PlayerGame{
				match_id:    m.metadata.match_id
				puuid:       p.puuid
				// Arena's teams are the subteams (stats.side_of).
				team_id:     if p.player_subteam_id != 0 { p.player_subteam_id } else { p.team_id }
				champion_id: p.champion_id
				position:    p.team_position
				win:         p.win
				kills:       p.kills
				deaths:      p.deaths
				assists:     p.assists
				cs:          p.total_minions_killed + p.neutral_minions_killed
				gold:        p.gold_earned
				damage:      p.total_damage_dealt_to_champions
				vision:      p.vision_score
			}
		}
	}
	mut ms := e.matches
	ms.save(store.StoredMatch{
		match_id:   m.metadata.match_id
		platform:   platform_id
		queue_id:   m.info.queue_id
		game_start: time.unix_milli(m.info.game_start_timestamp)
		duration_s: if m.info.game_duration > 0 {
			int(m.info.game_duration)
		} else {
			int((m.info.game_end_timestamp - m.info.game_start_timestamp) / 1000)
		}
		patch:      m.info.patch()
	}, rows)!
}

// record_ranks reads a player's ranked standings and records them as snapshots; it returns the
// standing in `queue` ('' reads every queue and returns nothing).
fn (mut e Engine) record_ranks(platform string, puuid string, queue string) !Standing {
	mut out := Standing{}
	for entry in e.source.league_entries(platform, puuid)! {
		if entry.queue_type !in ['RANKED_SOLO_5x5', 'RANKED_FLEX_SR'] {
			continue
		}
		snap := store.LpSnapshot{
			puuid:    puuid
			queue:    entry.queue_type
			taken_at: e.now()
			tier:     entry.tier
			division: entry.rank
			lp:       entry.league_points
			wins:     entry.wins
			losses:   entry.losses
		}
		e.snapshots.record(snap)!
		if entry.queue_type == queue {
			out = standing_of(snap)
		}
	}
	return out
}

// register gives the runner the engine's job handlers.
pub fn (mut e Engine) register(mut r jobs.Runner) {
	r.handle(job_match, fn [mut e] (j store.Job) ! {
		e.handle_match(j)!
	})
}

// keep_polling polls due accounts every `every`, at once while there is a backlog, until `stop`
// closes. It also publishes how many accounts each tier holds.
pub fn (mut e Engine) keep_polling(every time.Duration, stop chan bool) {
	mut reg := e.registry
	mut last_counts := time.Time{}
	for {
		n := e.poll_due() or {
			e.log.error('tracking round failed', obs.err_fields(err))
			0
		}
		if time.since(last_counts) > time.minute {
			last_counts = time.now()
			if counts := reg.tier_counts() {
				for tier, c in counts {
					e.metrics.set('tracking_accounts', 'Tracked accounts per polling tier',
						{
							'tier': tier
						}, c)
				}
			}
		}
		wait := if n >= e.batch { time.millisecond } else { every }
		select {
			_ := <-stop {
				return
			}
			wait {
			}
		}
	}
}
