module stats

import math
import store

// The statistics commands read the aggregates of #55 through this file. A number is published
// only above a minimum sample (docs/spikes/0002-stats-pipeline.md): a champion in a role needs
// `Minimums.champion` games to be ranked, a matchup or duo `pair`, a build choice `choice`.
// Smaller samples are hidden and counted, so a card can say how many were left out.

pub const min_champion_games = 1000
pub const min_pair_games = 400
pub const min_choice_games = 200
pub const min_patch_matches = 5000 // a newer patch is read once it has this many matches
pub const min_ranked_champions = 10 // a role's list is read from a patch that ranks this many
pub const tier_names = ['S+', 'S', 'A', 'B']
pub const stat_roles = ['TOP', 'JUNGLE', 'MIDDLE', 'BOTTOM', 'UTILITY']

@[params]
pub struct Minimums {
pub:
	champion int = min_champion_games
	pair     int = min_pair_games
	choice   int = min_choice_games
}

// rate is a percentage: 52.4 for 52.4%.
pub fn rate(part int, whole int) f64 {
	return if whole > 0 { 100.0 * f64(part) / f64(whole) } else { 0 }
}

// pick_patch is the patch the commands read for a bracket: the newest with `min_patch_matches`
// matches, or else the one with the most. None before anything was aggregated.
pub fn pick_patch(totals []store.StatTotal, bracket int) ?store.StatTotal {
	mut best := ?store.StatTotal(none)
	for t in totals.filter(it.bracket == bracket) {
		// totals come newest first
		if t.matches >= min_patch_matches {
			return t
		}
		if b := best {
			if t.matches > b.matches {
				best = t
			}
		} else {
			best = t
		}
	}
	return best
}

// patches_to_read are the patches the commands try for a bracket, in order: pick_patch's, then
// the older ones with `min_patch_matches` matches. A new patch has enough matches days before
// each champion and matchup has enough games; until then the older patch answers for them.
pub fn patches_to_read(totals []store.StatTotal, bracket int) []store.StatTotal {
	first := pick_patch(totals, bracket) or { return [] }
	mut out := [first]
	for t in totals {
		if t.bracket == bracket && t.patch != first.patch && t.matches >= min_patch_matches {
			out << t
		}
	}
	return out
}

// Ranked is a champion in a role with enough games, and its place in the tier list.
pub struct Ranked {
pub:
	champion  int
	role      string
	games     int
	wins      int
	win_rate  f64
	pick_rate f64
	ban_rate  f64
	score     f64
pub mut:
	tier int // index in tier_names
}

// RoleList is the tier list of one role.
pub struct RoleList {
pub:
	role    string
	ranked  []Ranked // by score, best first
	hidden  int      // champions played in this role with fewer games than the minimum
	games   int      // games of the role in the sample (two per match)
	matches int
}

// score orders the tier list: the win rate pulled towards 50% by `score_prior` imaginary games,
// so a small sample does not top the list, plus a little for being picked often.
const score_prior = 500.0
const score_pick_weight = 0.1 // points of score per point of pick rate

fn score(wins int, games int, pick_rate f64) f64 {
	shrunk := 100.0 * (f64(wins) + score_prior / 2) / (f64(games) + score_prior)
	return shrunk + score_pick_weight * math.min(pick_rate, 20.0)
}

// tier_cuts are the shares of the ranked champions in S+, S and A (the rest is B): the top 10%,
// the next 25%, the next 35%, at least one champion in S+.
const tier_cuts = [0.10, 0.35, 0.70]

// role_list ranks the champions of a role.
pub fn role_list(champions []store.ChampionStat, bans []store.BanStat, matches int, role string, m Minimums) RoleList {
	banned := ban_map(bans)
	mut ranked := []Ranked{}
	mut hidden := 0
	mut games := 0
	for c in champions {
		if c.role != role {
			continue
		}
		games += c.games
		if c.games < m.champion {
			hidden++
			continue
		}
		pick := rate(c.games, matches)
		ranked << Ranked{
			champion:  c.champion
			role:      role
			games:     c.games
			wins:      c.wins
			win_rate:  rate(c.wins, c.games)
			pick_rate: pick
			ban_rate:  rate(banned[c.champion] or { 0 }, matches)
			score:     score(c.wins, c.games, pick)
		}
	}
	ranked.sort_with_compare(fn (a &Ranked, b &Ranked) int {
		if a.score != b.score {
			return if a.score > b.score { -1 } else { 1 }
		}
		return a.champion - b.champion
	})
	for i in 0 .. ranked.len {
		ranked[i].tier = tier_of(i, ranked.len)
	}
	return RoleList{
		role:    role
		ranked:  ranked
		hidden:  hidden
		games:   games
		matches: matches
	}
}

fn tier_of(i int, n int) int {
	if i == 0 {
		return 0
	}
	for t, cut in tier_cuts {
		if f64(i) < cut * f64(n) {
			return t
		}
	}
	return tier_names.len - 1
}

fn ban_map(bans []store.BanStat) map[int]int {
	mut out := map[int]int{}
	for b in bans {
		out[b.champion] = b.bans
	}
	return out
}

// Banned is a champion and its ban rate.
pub struct Banned {
pub:
	champion int
	bans     int
	ban_rate f64
}

// most_banned are the `n` most banned champions.
pub fn most_banned(bans []store.BanStat, matches int, n int) []Banned {
	mut out := bans.filter(it.bans > 0).map(Banned{
		champion: it.champion
		bans:     it.bans
		ban_rate: math.min(rate(it.bans, matches), 100.0)
	})
	out.sort_with_compare(fn (a &Banned, b &Banned) int {
		if a.bans != b.bans {
			return b.bans - a.bans
		}
		return a.champion - b.champion
	})
	return out#[..n].clone()
}

// played_role is the role a champion is played in most; none when it was never played.
pub fn played_role(champions []store.ChampionStat, champion int) ?string {
	mut best := ?store.ChampionStat(none)
	for c in champions {
		if c.champion != champion {
			continue
		}
		if b := best {
			if c.games > b.games {
				best = c
			}
		} else {
			best = c
		}
	}
	if b := best {
		return b.role
	}
	return none
}

// Pick is one build choice or one matchup, with enough games.
pub struct Pick {
pub:
	choice   string // the choice's text, or the other champion's number for a pair
	role     string // for pairs: the other champion's role
	games    int
	wins     int
	win_rate f64
	share    f64 // of the champion's games in the role
}

// best_choice is the choice of a kind with the highest win rate among those with enough games
// and at least `min_share` of the games, or the most played when `popular`.
pub fn best_choice(choices []store.ChoiceStat, kind string, games int, m Minimums, popular bool) ?Pick {
	picks := choice_picks(choices, kind, games, m)
	mut best := ?Pick(none)
	for p in picks {
		if !popular && p.share < min_share {
			continue
		}
		if b := best {
			better := if popular { p.games > b.games } else { p.win_rate > b.win_rate }
			if better {
				best = p
			}
		} else {
			best = p
		}
	}
	return best
}

const min_share = 5.0 // percent of the games: a page few people play is not the one to copy

// choice_picks are the choices of a kind with enough games, most played first.
pub fn choice_picks(choices []store.ChoiceStat, kind string, games int, m Minimums) []Pick {
	mut out := choices.filter(it.kind == kind && it.games >= m.choice).map(Pick{
		choice:   it.choice
		games:    it.games
		wins:     it.wins
		win_rate: rate(it.wins, it.games)
		share:    rate(it.games, games)
	})
	out.sort_with_compare(fn (a &Pick, b &Pick) int {
		if a.games != b.games {
			return b.games - a.games
		}
		return compare_strings(a.choice, b.choice)
	})
	return out
}

// add_champions adds the games and wins of several patches, champion by champion and role by role.
pub fn add_champions(patches [][]store.ChampionStat) []store.ChampionStat {
	mut at := map[string]int{}
	mut out := []store.ChampionStat{}
	for rows in patches {
		for c in rows {
			key := '${c.role}|${c.champion}'
			if i := at[key] {
				out[i] = store.ChampionStat{
					...out[i]
					games: out[i].games + c.games
					wins:  out[i].wins + c.wins
				}
				continue
			}
			at[key] = out.len
			out << c
		}
	}
	return out
}

// add_pairs adds the games and wins of several patches, pair by pair. A matchup changes little
// between two patches, and alone most of them never reach the minimum.
pub fn add_pairs(patches [][]store.PairStat) []store.PairStat {
	mut at := map[string]int{}
	mut out := []store.PairStat{}
	for rows in patches {
		for p in rows {
			key := '${p.kind}|${p.role}|${p.champion}|${p.other_role}|${p.other}'
			if i := at[key] {
				out[i] = store.PairStat{
					...out[i]
					games: out[i].games + p.games
					wins:  out[i].wins + p.wins
				}
				continue
			}
			at[key] = out.len
			out << p
		}
	}
	return out
}

// Matchups are a champion's lane opponents and duo partners with enough games.
pub struct Matchups {
pub:
	hard   []Pick // lowest win rate first, below 50%
	easy   []Pick // highest first, above 50%
	duos   []Pick // highest first
	hidden int    // pairs with fewer games than the minimum
}

pub fn matchups(pairs []store.PairStat, m Minimums, n int) Matchups {
	mut vs := []Pick{}
	mut with := []Pick{}
	mut hidden := 0
	for p in pairs {
		if p.games < m.pair {
			hidden++
			continue
		}
		pick := Pick{
			choice:   p.other.str()
			role:     p.other_role
			games:    p.games
			wins:     p.wins
			win_rate: rate(p.wins, p.games)
		}
		if p.kind == store.pair_vs {
			vs << pick
		} else {
			with << pick
		}
	}
	by_rate := fn (a &Pick, b &Pick) int {
		if a.win_rate != b.win_rate {
			return if a.win_rate > b.win_rate { -1 } else { 1 }
		}
		return b.games - a.games
	}
	vs.sort_with_compare(by_rate)
	with.sort_with_compare(by_rate)
	mut hard := vs.filter(it.win_rate < 50.0)
	hard.reverse_in_place()
	return Matchups{
		hard:   hard#[..n].clone()
		easy:   vs.filter(it.win_rate > 50.0)#[..n].clone()
		duos:   with#[..n].clone()
		hidden: hidden
	}
}
