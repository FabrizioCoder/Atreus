module stats

import math

// Balanced 5v5 teams for a custom game (#51). Every split of the ten players into two teams of
// five is tried (126 of them, with the first player always on team 1) and, within each team,
// every way to give out the five roles (120). A split costs its score difference in percent
// plus `team_role_weight` for each player outside the roles they asked for, so one player off
// role weighs as much as 3% of difference. The order is total: the cost, then the difference,
// then the split itself, so the same input always gives the same teams.

pub const team_size = 5
pub const team_role_weight = 3.0 // percent of difference per player off role
pub const team_second_choice = 0.25 // a later preference costs a quarter of being off role

// TeamPlayer is one of the ten: a score and the roles asked for, in order. No roles: any role.
pub struct TeamPlayer {
pub:
	score f64
	prefs []string // from scout_roles
}

// TeamSplit is one proposal. `teams[t]` lists player indexes in role order (top to support).
pub struct TeamSplit {
pub:
	teams  [][]int
	roles  []string // the role of each player, by player index
	totals []f64
	diff   f64   // |team 1 − team 2| / the mean team total
	off    []int // players outside the roles they asked for, by index
	cost   f64
	mask   int // team 1 as a bit set, for the order
}

// percent is the difference shown on the card: 1.4 for 1.4%.
pub fn (s TeamSplit) percent() f64 {
	return s.diff * 100
}

// satisfied counts the players in a role they asked for, or who asked for none.
pub fn (s TeamSplit) satisfied() int {
	return s.roles.len - s.off.len
}

fn role_cost(p TeamPlayer, role string) f64 {
	if p.prefs.len == 0 || p.prefs[0] == role {
		return 0
	}
	return if role in p.prefs { team_second_choice } else { 1.0 }
}

// role_orders lists the 120 ways to give out the five roles, in a fixed order.
fn role_orders() [][]int {
	mut out := [][]int{}
	mut cur := []int{}
	mut used := []bool{len: team_size}
	permute(mut out, mut cur, mut used)
	return out
}

fn permute(mut out [][]int, mut cur []int, mut used []bool) {
	if cur.len == team_size {
		out << cur.clone()
		return
	}
	for i in 0 .. team_size {
		if used[i] {
			continue
		}
		used[i] = true
		cur << i
		permute(mut out, mut cur, mut used)
		cur.delete_last()
		used[i] = false
	}
}

// best_roles gives a team its roles: the cheapest order, the first one found on a tie.
// orders[k][j] is the role (index in scout_roles) of the team's j-th player.
fn best_roles(players []TeamPlayer, team []int, orders [][]int) ([]int, f64) {
	mut best := 0
	mut best_cost := -1.0
	for k, o in orders {
		mut c := 0.0
		for j, p in team {
			c += role_cost(players[p], scout_roles[o[j]])
		}
		if best_cost < 0 || c < best_cost {
			best, best_cost = k, c
		}
	}
	return orders[best], best_cost
}

// balance returns the `max` best splits, best first; none unless there are exactly ten players.
pub fn balance(players []TeamPlayer, max int) []TeamSplit {
	if players.len != 2 * team_size || max <= 0 {
		return []
	}
	orders := role_orders()
	mut splits := []TeamSplit{}
	for mask in 0 .. 1 << players.len {
		if mask & 1 == 0 || bit_count(mask) != team_size {
			continue
		}
		mut sides := [][]int{len: 2}
		for i in 0 .. players.len {
			sides[if mask & (1 << i) != 0 { 0 } else { 1 }] << i
		}
		mut roles := []string{len: players.len}
		mut teams := [][]int{len: 2}
		mut totals := []f64{len: 2}
		mut off := []int{}
		mut cost := 0.0
		for t, side in sides {
			order, c := best_roles(players, side, orders)
			cost += c
			mut by_role := []int{len: team_size}
			for j, p in side {
				roles[p] = scout_roles[order[j]]
				by_role[order[j]] = p
				totals[t] += players[p].score
				if role_cost(players[p], roles[p]) >= 1.0 {
					off << p
				}
			}
			teams[t] = by_role
		}
		mean := (totals[0] + totals[1]) / 2
		diff := if mean > 0 { math.abs(totals[0] - totals[1]) / mean } else { 0.0 }
		off.sort()
		splits << TeamSplit{
			teams:  teams
			roles:  roles
			totals: totals
			diff:   diff
			off:    off
			cost:   diff * 100 + team_role_weight * cost
			mask:   mask
		}
	}
	splits.sort_with_compare(fn (a &TeamSplit, b &TeamSplit) int {
		if a.cost != b.cost {
			return if a.cost < b.cost { -1 } else { 1 }
		}
		if a.diff != b.diff {
			return if a.diff < b.diff { -1 } else { 1 }
		}
		return a.mask - b.mask
	})
	return if splits.len > max { splits[..max] } else { splits }
}

fn bit_count(v int) int {
	mut n := 0
	mut x := v
	for x != 0 {
		n += x & 1
		x >>= 1
	}
	return n
}

// team_score is a player's score: their place on the ladder (`ladder_value`) moved by their
// form, up to half a tier (±200) for a 100% or 0% win rate over `full` recent games or more,
// less over fewer games.
pub fn team_score(ladder f64, wins int, games int, full int) f64 {
	if games == 0 || full <= 0 {
		return ladder
	}
	weight := if games >= full { 1.0 } else { f64(games) / full }
	return ladder + (f64(wins) / games - 0.5) * 400 * weight
}
