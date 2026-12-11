module stats

import time

// Recaps (#48): a server's day or week from what tracking stored, the games of its tracked
// players and their LP snapshots. No Riot call is made for them.

pub struct RecapGame {
pub:
	ended    time.Time
	win      bool
	kills    int
	deaths   int
	assists  int
	champion int
}

// RecapPlayer is one person: their accounts' games in the period, and the Solo/Duo LP they
// moved, none when no snapshot fell in the period.
pub struct RecapPlayer {
pub:
	key   string
	name  string
	games []RecapGame
	lp    ?int
}

pub struct RecapAward {
pub:
	name     string
	value    f64 // LP, games, KDA or losses in a row
	champion int // the person's most played champion in the period; 0 without games
}

pub struct RaceRow {
pub:
	name     string
	lp       int
	champion int
}

pub struct Recap {
pub:
	games      int // every tracked game in the period
	climber    ?RecapAward
	most_games ?RecapAward
	best_kda   ?RecapAward
	tilter     ?RecapAward
	race       []RaceRow // most LP first
}

pub const recap_kda_games = 3 // games needed for the best KDA
pub const recap_tilt_streak = 2 // losses in a row needed to be the tilter

// main_champion is the champion played most, the most recent first among ties.
pub fn main_champion(games []RecapGame) int {
	mut count := map[int]int{}
	mut last := map[int]i64{}
	for g in games {
		count[g.champion]++
		if g.ended.unix() > last[g.champion] {
			last[g.champion] = g.ended.unix()
		}
	}
	mut best := 0
	for c, n in count {
		if best == 0 || n > count[best] || (n == count[best] && last[c] > last[best])
			|| (n == count[best] && last[c] == last[best] && c < best) {
			best = c
		}
	}
	return best
}

pub fn kda_of(games []RecapGame) f64 {
	mut k, mut d, mut a := 0, 0, 0
	for g in games {
		k += g.kills
		d += g.deaths
		a += g.assists
	}
	return f64(k + a) / f64(if d > 0 { d } else { 1 })
}

// losing_streak is the most losses in a row.
pub fn losing_streak(games []RecapGame) int {
	mut sorted := games.clone()
	sorted.sort(a.ended < b.ended)
	mut best := 0
	mut run := 0
	for g in sorted {
		run = if g.win { 0 } else { run + 1 }
		if run > best {
			best = run
		}
	}
	return best
}

// better is how an award picks between two people: the higher value, then the name.
fn better(value f64, name string, best ?RecapAward) bool {
	b := best or { return true }
	if value != b.value {
		return value > b.value
	}
	return name.to_lower() < b.name.to_lower()
}

fn award(name string, champion int, value f64) RecapAward {
	return RecapAward{
		name:     name
		value:    value
		champion: champion
	}
}

pub fn recap(players []RecapPlayer) Recap {
	mut games := 0
	mut climber := ?RecapAward(none)
	mut most := ?RecapAward(none)
	mut kda := ?RecapAward(none)
	mut tilter := ?RecapAward(none)
	mut race := []RaceRow{}
	for p in players {
		games += p.games.len
		champion := main_champion(p.games)
		if lp := p.lp {
			race << RaceRow{
				name:     p.name
				lp:       lp
				champion: champion
			}
			if lp > 0 && better(lp, p.name, climber) {
				climber = award(p.name, champion, lp)
			}
		}
		if p.games.len > 0 && better(p.games.len, p.name, most) {
			most = award(p.name, champion, p.games.len)
		}
		if p.games.len >= recap_kda_games {
			k := kda_of(p.games)
			if better(k, p.name, kda) {
				kda = award(p.name, champion, k)
			}
		}
		streak := losing_streak(p.games)
		if streak >= recap_tilt_streak && better(streak, p.name, tilter) {
			tilter = award(p.name, champion, streak)
		}
	}
	race.sort_with_compare(fn (a &RaceRow, b &RaceRow) int {
		if a.lp != b.lp {
			return if a.lp > b.lp { -1 } else { 1 }
		}
		return compare_strings(a.name.to_lower(), b.name.to_lower())
	})
	return Recap{
		games:      games
		climber:    climber
		most_games: most
		best_kda:   kda
		tilter:     tilter
		race:       race
	}
}

// race_rows keeps `max` rows of the race: the top ones and the two at the bottom, so the
// biggest losses stay on the card.
pub fn race_rows(race []RaceRow, max int) []RaceRow {
	if race.len <= max {
		return race
	}
	if max < 4 {
		return race[..max]
	}
	mut out := race[..max - 2].clone()
	out << race[race.len - 2..]
	return out
}

// lp_moved is the LP between two standings, across divisions and tiers; none when either is
// not a ranked standing.
pub fn lp_moved(from_tier string, from_division string, from_lp int, to_tier string, to_division string, to_lp int) ?int {
	a := ladder_value(from_tier, from_division, from_lp)?
	b := ladder_value(to_tier, to_division, to_lp)?
	return int(b - a)
}
