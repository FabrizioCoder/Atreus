module stats

import store
import time

// The ranked ladder as one number line, so LP history draws as one continuous graph: every
// division is 100 points (Iron IV 0 = 0, Iron III 0 = 100 … Diamond I 0 = 2700) and the apex
// tiers share one scale above Diamond, since their LP has no cap (Master 0 LP = 2800).

pub const divided_tiers = ['IRON', 'BRONZE', 'SILVER', 'GOLD', 'PLATINUM', 'EMERALD', 'DIAMOND']
pub const apex_tiers = ['MASTER', 'GRANDMASTER', 'CHALLENGER']
pub const apex_floor = 2800.0

const divisions = ['IV', 'III', 'II', 'I']

pub fn is_apex(tier string) bool {
	return tier.to_upper() in apex_tiers
}

// ladder_value places a standing on the line; none for a tier Riot does not publish.
pub fn ladder_value(tier string, division string, lp int) ?f64 {
	t := tier.to_upper()
	if t in apex_tiers {
		return apex_floor + lp
	}
	ti := divided_tiers.index(t)
	di := divisions.index(division.to_upper())
	if ti < 0 || di < 0 {
		return none
	}
	return f64(ti * 400 + di * 100 + lp)
}

// ladder_tier is the standing at a point of the line: the tier and division ('EMERALD', 'II'),
// or an apex tier without division ('MASTER', '') above Diamond.
pub fn ladder_tier(v f64) (string, string) {
	if v >= apex_floor {
		return 'MASTER', ''
	}
	clamped := if v < 0 { 0.0 } else { v }
	idx := int(clamped / 100)
	return divided_tiers[idx / 4], divisions[idx % 4]
}

// Floor is the bottom of a division on the line, for the graph's guides.
pub struct Floor {
pub:
	value    f64
	tier     string // EMERALD; MASTER for the apex floor
	division int    // 1 … 4; 0 for the apex floor
}

// floors lists the division floors from the one at or below `lo` to the one at or below `hi`.
// At most `max` are returned, the highest ones, so a long climb keeps its top readable.
pub fn floors(lo f64, hi f64, max int) []Floor {
	mut out := []Floor{}
	if hi < lo {
		return out
	}
	start := if lo >= apex_floor { apex_floor } else { f64(int(lo / 100) * 100) }
	mut v := if start < 0 { 0.0 } else { start }
	for v <= hi {
		if v >= apex_floor {
			out << Floor{
				value: apex_floor
				tier:  'MASTER'
			}
			break
		}
		idx := int(v / 100)
		out << Floor{
			value:    v
			tier:     divided_tiers[idx / 4]
			division: 4 - idx % 4
		}
		v += 100
	}
	return if out.len > max { out[out.len - max..] } else { out }
}

// lp_deltas finds the LP each game of a ranked queue won or lost: the difference between the
// snapshot just before it ended and the first one after, when no other game of that queue fell
// between the two. Games without such a pair are left out. `snaps` are oldest first.
pub fn lp_deltas(games []Game, snaps []store.LpSnapshot, queue_id int) map[string]int {
	mut out := map[string]int{}
	ranked := games.filter(it.queue == queue_id)
	for g in ranked {
		mut prev := -1
		mut next := -1
		for i, sn in snaps {
			if sn.taken_at < g.ended {
				prev = i
			} else {
				next = i
				break
			}
		}
		if prev < 0 || next < 0 {
			continue
		}
		from := snaps[prev].taken_at
		to := snaps[next].taken_at
		if ranked.filter(it.ended > from && it.ended <= to).len != 1 {
			continue
		}
		a := ladder_value(snaps[prev].tier, snaps[prev].division, snaps[prev].lp) or { continue }
		b := ladder_value(snaps[next].tier, snaps[next].division, snaps[next].lp) or { continue }
		out[g.match_id] = int(b - a)
	}
	return out
}

// session_games are the newest games played in one sitting: each began less than `gap` after
// the one before it ended. Newest first, as `games`.
pub fn session_games(games []Game, gap time.Duration) []Game {
	if games.len == 0 {
		return []
	}
	mut n := 1
	for n < games.len {
		started := games[n - 1].ended.add(-games[n - 1].seconds * time.second)
		if started - games[n].ended > gap {
			break
		}
		n++
	}
	return games[..n]
}

// RankMove is what a game did to a player's rank, for the announcements (#44).
pub enum RankMove {
	none
	placement // the first tier of the season
	promotion
	demotion
	peak // an apex tier's LP past a new hundred
}

// rank_step orders tiers and divisions: Iron IV is 0, Diamond I is 27, then Master, Grandmaster
// and Challenger; none for a tier Riot does not publish, such as unranked.
pub fn rank_step(tier string, division string) ?int {
	t := tier.to_upper()
	ai := apex_tiers.index(t)
	if ai >= 0 {
		return 28 + ai
	}
	ti := divided_tiers.index(t)
	di := divisions.index(division.to_upper())
	if ti < 0 || di < 0 {
		return none
	}
	return ti * 4 + di
}

// rank_move compares the standing before a game with the one after. Only a change of tier or
// division counts, so a promotion series announces nothing until it is won. An apex player has
// no division to cross: passing a new hundred LP is announced instead, against `best`, the
// highest LP recorded before in that tier (-1 when none).
pub fn rank_move(before_tier string, before_division string, after_tier string, after_division string, after_lp int, best int) RankMove {
	to := rank_step(after_tier, after_division) or { return .none }
	from := rank_step(before_tier, before_division) or { return .placement }
	if to > from {
		return .promotion
	}
	if to < from {
		return .demotion
	}
	if is_apex(after_tier) && best >= 0 && after_lp >= 100 && after_lp / 100 > best / 100 {
		return .peak
	}
	return .none
}

// LpPoint is one recorded standing on the ladder line.
pub struct LpPoint {
pub:
	at       time.Time
	value    f64
	tier     string
	division string
	lp       int
}

// LpHistory sums up recorded standings for /graph lp (#49).
pub struct LpHistory {
pub:
	points     []LpPoint // oldest first; unranked snapshots are left out
	net        int       // LP from the first point to the last
	peak       int       // the index of the highest point, the latest among equals
	games      int       // ranked games between the first and the last point
	promotions []int     // indexes of the points where the tier went up
}

fn tier_order(tier string) int {
	t := tier.to_upper()
	i := divided_tiers.index(t)
	return if i >= 0 { i } else { divided_tiers.len + apex_tiers.index(t) }
}

// lp_history reads snapshots, oldest first.
pub fn lp_history(snaps []store.LpSnapshot) LpHistory {
	mut points := []LpPoint{}
	mut first_games := -1
	mut last_games := 0
	for s in snaps {
		v := ladder_value(s.tier, s.division, s.lp) or { continue }
		points << LpPoint{
			at:       s.taken_at
			value:    v
			tier:     s.tier.to_upper()
			division: s.division
			lp:       s.lp
		}
		if first_games < 0 {
			first_games = s.wins + s.losses
		}
		last_games = s.wins + s.losses
	}
	if points.len == 0 {
		return LpHistory{}
	}
	mut peak := 0
	mut promotions := []int{}
	for i, p in points {
		if p.value >= points[peak].value {
			peak = i
		}
		if i > 0 && tier_order(p.tier) > tier_order(points[i - 1].tier) {
			promotions << i
		}
	}
	return LpHistory{
		points:     points
		net:        int(points.last().value - points[0].value)
		peak:       peak
		games:      if last_games > first_games { last_games - first_games } else { 0 }
		promotions: promotions
	}
}
