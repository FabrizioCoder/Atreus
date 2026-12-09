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
