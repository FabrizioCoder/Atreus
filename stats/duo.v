module stats

import math
import time

// /duo (#78): who in a server a player should duo with. Pairs Riot does not let queue together
// are left out first; the rest are scored on their games together, their roles, how close their
// ranks are and how recently they played.

pub const duo_days = 30 // without a game for this long, nobody is suggested
pub const duo_role_games = 30 // the newest games that decide a main role

// What each part of the score is worth; together they are 100.
const duo_together = 40.0
const duo_roles = 30.0
const duo_rank = 20.0
const duo_active = 10.0

// duo_prior pulls a record towards even: 1 of 1 together is not a 100% duo.
const duo_prior = 10.0

pub struct DuoRank {
pub:
	tier     string // '' when unranked or unknown
	division string
	lp       int
}

// can_queue says whether Riot lets two ranks queue as a pair. The rules are those of
// support.riotgames.com, "Ranked Tiers, Divisions, and Queues" (2026-05-07); docs/commands.md
// repeats them. Riot's table has rows that disagree (Diamond I lists Diamond II, which does not
// list it back): a pair needs both.
pub fn can_queue(a DuoRank, b DuoRank, flex bool, platform string) bool {
	if flex {
		return flex_allows(a, b) && flex_allows(b, a)
	}
	x := rank_step(a.tier, a.division) or { return false }
	y := rank_step(b.tier, b.division) or { return false }
	if platform == 'kr' && (x >= step_master || y >= step_master) {
		return false
	}
	return solo_allows(x, a.lp, y, b.lp) && solo_allows(y, b.lp, x, a.lp)
}

// Steps of rank_step: four divisions a tier from Iron IV, 0.
const step_silver = 8
const step_gold = 12
const step_platinum = 16
const step_emerald = 20
const step_diamond = 24
const step_master = 28

const solo_master_lp = 200 // a Master player under it may duo with Diamond I
const solo_apex_gap = 400 // LP between two Master players

// solo_allows is a row of Riot's table: whether a player at step `x` may queue with one at `y`.
fn solo_allows(x int, x_lp int, y int, y_lp int) bool {
	lo, hi := match true {
		x < step_silver { // Iron and Bronze: up to Silver
			0, step_gold - 1
		}
		x < step_gold { // Silver: Iron to Gold
			0, step_platinum - 1
		}
		x < step_platinum { // Gold: Silver to Platinum
			step_silver, step_emerald - 1
		}
		x < step_emerald { // Platinum: Gold to Emerald
			step_gold, step_diamond - 1
		}
		x < step_diamond { // Emerald: Platinum to Diamond III
			step_platinum, step_diamond + 1
		}
		x < step_master - 1 { // Diamond IV to II: Emerald II to Diamond II
			step_emerald + 2, step_diamond + 2
		}
		x == step_master - 1 { // Diamond I: Diamond III to Master
			step_diamond + 1, step_master
		}
		x == step_master { // Master: Diamond I and Master
			step_master - 1, step_master
		}
		else { // Grandmaster and Challenger play alone
			1, 0
		}
	}
	if y < lo || y > hi {
		return false
	}
	if x == step_master && y == step_master {
		return math.abs(x_lp - y_lp) <= solo_apex_gap
	}
	if x == step_master {
		return x_lp < solo_master_lp
	}
	return y != step_master || y_lp < solo_master_lp
}

// flex_allows: anyone up to Diamond plays with anyone; Master and above, from Emerald.
fn flex_allows(a DuoRank, b DuoRank) bool {
	if !is_apex(a.tier) {
		return true
	}
	step := rank_step(b.tier, b.division) or { return false }
	return step >= step_emerald
}

pub enum RoleFit {
	unknown // one of them has no main role
	same
	apart
	close // they meet often on the map
	lane  // bot lane together
}

pub fn role_fit(a string, b string) RoleFit {
	if a == '' || b == '' {
		return .unknown
	}
	if a == b {
		return .same
	}
	pair := [a, b]
	if 'BOTTOM' in pair && 'UTILITY' in pair {
		return .lane
	}
	return if 'JUNGLE' in pair && 'BOTTOM' !in pair { .close } else { .apart }
}

fn (f RoleFit) value() f64 {
	return match f {
		.lane { 1.0 }
		.close { 0.8 }
		.apart, .unknown { 0.5 }
		.same { 0.0 }
	}
}

// DuoPlayer is a person with what is stored about them.
pub struct DuoPlayer {
pub:
	key    string
	name   string
	ranks  []DuoRank // one for each account on the region asked for
	games  []Game    // the last duo_days, newest first
	shared []Game    // the games that members of the server shared
}

// DuoPick is a suggestion with the reasons for it.
pub struct DuoPick {
pub:
	key      string
	name     string
	rank     DuoRank
	role     string // TOP … UTILITY; '' when unknown
	champion int    // the most played of late
	fit      RoleFit
	together Record
	steps    ?int // divisions between them; none when either has no rank
	lp_gap   int  // LP between them, for two players above Diamond
	last     time.Time
	score    f64
}

pub struct DuoPicks {
pub:
	role  string    // the main role of who asks
	picks []DuoPick // best first
	apart int       // people who cannot queue with them
	away  int       // people who have not played for duo_days
}

// rift_games keeps the games that have positions.
fn rift_games(games []Game) []Game {
	return games.filter(it.counts() && it.position !in ['', 'Invalid'])
}

// duo_role is the role played most in the newest games on Summoner's Rift.
fn duo_role(games []Game) string {
	return main_role(rift_games(games)#[..duo_role_games])
}

// duo_picks ranks `others` for `me`, whose rank is `rank`.
pub fn duo_picks(me DuoPlayer, rank DuoRank, others []DuoPlayer, flex bool, platform string, now time.Time) DuoPicks {
	role := duo_role(me.games)
	mine := rift_games(me.shared)
	mut picks := []DuoPick{}
	mut apart := 0
	mut away := 0
	for p in others {
		theirs := closest_rank(rank, p.ranks, flex, platform) or {
			apart++
			continue
		}
		recent := p.games.filter(it.counts())
		if recent.len == 0 || now - recent[0].ended > duo_days * 24 * time.hour {
			away++
			continue
		}
		their_role := duo_role(p.games)
		lines := champion_lines(recent)
		pick := DuoPick{
			key:      p.key
			name:     p.name
			rank:     theirs
			role:     their_role
			champion: lines[0].champion
			fit:      role_fit(role, their_role)
			together: record(squad([mine, rift_games(p.shared)]).map(it.win))
			steps:    steps_between(rank, theirs)
			lp_gap:   math.abs(rank.lp - theirs.lp)
			last:     recent[0].ended
		}
		picks << DuoPick{
			...pick
			score: duo_score(pick, rank, now)
		}
	}
	picks.sort_with_compare(fn (a &DuoPick, b &DuoPick) int {
		if a.score != b.score {
			return if a.score > b.score { -1 } else { 1 }
		}
		if a.name != b.name {
			return compare_strings(a.name.to_lower(), b.name.to_lower())
		}
		return compare_strings(a.key, b.key)
	})
	return DuoPicks{
		role:  role
		picks: picks
		apart: apart
		away:  away
	}
}

// closest_rank is the rank of the account nearest to `rank` among those that can queue with it.
fn closest_rank(rank DuoRank, ranks []DuoRank, flex bool, platform string) ?DuoRank {
	mut best := ?DuoRank(none)
	mut best_gap := f64(0)
	for r in ranks {
		if !can_queue(rank, r, flex, platform) {
			continue
		}
		// An account without a rank comes after any that has one.
		gap := ladder_gap(rank, r) or { 1e9 }
		if best == none || gap < best_gap {
			best = r
			best_gap = gap
		}
	}
	return best
}

fn ladder_gap(a DuoRank, b DuoRank) ?f64 {
	x := ladder_value(a.tier, a.division, a.lp)?
	y := ladder_value(b.tier, b.division, b.lp)?
	return math.abs(x - y)
}

fn steps_between(a DuoRank, b DuoRank) ?int {
	x := rank_step(a.tier, a.division)?
	y := rank_step(b.tier, b.division)?
	return math.abs(x - y)
}

fn duo_score(p DuoPick, rank DuoRank, now time.Time) f64 {
	n := f64(p.together.wins + p.together.losses)
	rate := (p.together.wins + duo_prior / 2) / (n + duo_prior)
	// 30% together is worth nothing, 70% everything, and no games the middle.
	together := math.clamp((rate - 0.3) / 0.4, 0, 1)
	// Two tiers apart is worth nothing.
	close := if gap := ladder_gap(rank, p.rank) { math.clamp(1 - gap / 800, 0, 1) } else { 0.5 }
	days := (now - p.last).hours() / 24
	active := math.clamp(1 - days / duo_days, 0, 1)
	return duo_together * together + duo_roles * p.fit.value() + duo_rank * close +
		duo_active * active
}
