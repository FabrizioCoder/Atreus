module stats

import riot
import time

// Game is one player's line in one match: what /profile, /history and /compare aggregate.
pub struct Game {
pub:
	match_id      string
	queue         int
	ended         time.Time
	minutes       f64
	champion      int
	champion_name string // the match's internal name ('MonkeyKing'), not the localized one
	position      string // TOP JUNGLE MIDDLE BOTTOM UTILITY; '' outside Summoner's Rift
	win           bool
	kills         int
	deaths        int
	assists       int
	cs            int
	items         []int // the six item slots; 0 is empty. The trinket is left out.
	placement     int   // Arena: 1 to 8; 0 elsewhere
	partner       int   // Arena: the duo partner's champion; 0 elsewhere
	seconds       i64
	team          int // 100 blue, 200 red; Arena: the subteam
	vision        int // vision score
	damage        int // damage dealt to champions
}

// arena_queues are the queue IDs of Arena.
pub const arena_queues = [1700, 1710]

pub fn (g Game) is_arena() bool {
	return g.queue in arena_queues
}

// games_of takes a player's line out of each match, newest first. Remakes are left out: they
// count for nothing in the client either.
pub fn games_of(puuid string, matches []riot.Match) []Game {
	mut out := []Game{}
	for m in matches {
		if m.info.remake() {
			continue
		}
		for p in m.info.participants {
			if p.puuid != puuid {
				continue
			}
			mut partner := 0
			if m.info.queue_id in arena_queues && p.player_subteam_id != 0 {
				for o in m.info.participants {
					if o.puuid != puuid && o.player_subteam_id == p.player_subteam_id {
						partner = o.champion_id
					}
				}
			}
			end_ms := if m.info.game_end_timestamp > 0 {
				m.info.game_end_timestamp
			} else {
				m.info.game_creation + m.info.game_duration * 1000
			}
			out << Game{
				match_id:      m.metadata.match_id
				queue:         m.info.queue_id
				ended:         time.unix_milli(end_ms)
				minutes:       f64(m.info.game_duration) / 60.0
				champion:      p.champion_id
				champion_name: p.champion_name
				position:      p.team_position
				win:           p.win
				kills:         p.kills
				deaths:        p.deaths
				assists:       p.assists
				cs:            p.cs()
				items:         [p.item0, p.item1, p.item2, p.item3, p.item4, p.item5]
				placement:     p.placement
				partner:       partner
				seconds:       m.info.game_duration
				team:          if p.player_subteam_id != 0 {
					p.player_subteam_id
				} else {
					p.team_id
				}
				vision:        p.vision_score
				damage:        p.total_damage_dealt_to_champions
			}
			break
		}
	}
	out.sort(a.ended > b.ended)
	return out
}

// form is the result of the last `n` games, newest first; true is a win.
pub fn form(games []Game, n int) []bool {
	return games[..if games.len < n { games.len } else { n }].map(it.win)
}

pub struct Record {
pub:
	wins   int
	losses int
}

pub fn (r Record) rate() f64 {
	return if r.wins + r.losses == 0 { 0 } else { f64(r.wins) / f64(r.wins + r.losses) }
}

pub fn record(results []bool) Record {
	wins := results.filter(it).len
	return Record{
		wins:   wins
		losses: results.len - wins
	}
}

// Streak is the run of equal results ending with the newest game.
pub struct Streak {
pub:
	win   bool
	count int
}

pub fn streak(results []bool) Streak {
	if results.len == 0 {
		return Streak{}
	}
	mut n := 1
	for n < results.len && results[n] == results[0] {
		n++
	}
	return Streak{
		win:   results[0]
		count: n
	}
}

// ChampionLine adds up a player's games on one champion.
pub struct ChampionLine {
pub:
	champion int
	name     string
	games    int
	wins     int
	kills    int
	deaths   int
	assists  int
	cs       int
	minutes  f64
	last     time.Time
}

pub fn (c ChampionLine) winrate() f64 {
	return if c.games == 0 { 0 } else { f64(c.wins) / f64(c.games) }
}

// kda is (kills + assists) / deaths, with deaths counted as 1 when there were none, as the
// client shows it.
pub fn (c ChampionLine) kda() f64 {
	return f64(c.kills + c.assists) / f64(if c.deaths == 0 { 1 } else { c.deaths })
}

pub fn (c ChampionLine) cs_per_min() f64 {
	return if c.minutes <= 0 { 0 } else { f64(c.cs) / c.minutes }
}

// champion_lines groups games by champion: most played first, then most wins, then the most
// recently played.
pub fn champion_lines(games []Game) []ChampionLine {
	mut by := map[int]ChampionLine{}
	mut order := []int{}
	for g in games {
		c := by[g.champion] or {
			order << g.champion
			ChampionLine{
				champion: g.champion
				name:     g.champion_name
				last:     g.ended
			}
		}
		by[g.champion] = ChampionLine{
			...c
			games:   c.games + 1
			wins:    c.wins + if g.win { 1 } else { 0 }
			kills:   c.kills + g.kills
			deaths:  c.deaths + g.deaths
			assists: c.assists + g.assists
			cs:      c.cs + g.cs
			minutes: c.minutes + g.minutes
			last:    if g.ended > c.last { g.ended } else { c.last }
		}
	}
	mut out := order.map(by[it])
	out.sort_with_compare(fn (a &ChampionLine, b &ChampionLine) int {
		if a.games != b.games {
			return b.games - a.games
		}
		if a.wins != b.wins {
			return b.wins - a.wins
		}
		return if a.last > b.last {
			-1
		} else if a.last < b.last {
			1
		} else {
			0
		}
	})
	return out
}

// main_role is the position played most, '' when no game has one. Ties go to the position
// played most recently.
pub fn main_role(games []Game) string {
	mut count := map[string]int{}
	mut best := ''
	for g in games {
		if g.position == '' || g.position == 'Invalid' {
			continue
		}
		count[g.position]++
	}
	for g in games {
		if g.position == '' || g.position == 'Invalid' {
			continue
		}
		if best == '' || count[g.position] > count[best] {
			best = g.position
		}
	}
	return best
}
