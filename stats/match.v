module stats

import math
import riot

// One game in depth (#32): the Atreus score, kill participation, the lane opponent, and what the
// timeline says (gold lead per minute and the objectives).

pub const blue = 100
pub const red = 200

// Score is the Atreus score of one player: 0 to 100, from kill participation, damage share,
// KDA, vision and farm. Supports are not judged on farm, and Arena, which has neither wards nor
// minions, is judged on the first three alone.
pub struct Score {
pub:
	puuid     string
	value     int
	kp        f64 // 0..1
	kills     int // the team's kills
	involved  int // kills and assists of the player
	dmg_share f64 // 0..1 of the team's damage to champions
	highlight Highlight
}

// Highlight is what the player did best, for the one-line sentence under the score.
pub enum Highlight {
	kill_participation
	damage
	deathless
	vision
	farm
}

pub fn team_kills(m riot.Match, team int) int {
	mut n := 0
	for p in m.info.participants {
		if side_of(p) == team {
			n += p.kills
		}
	}
	return n
}

fn team_damage(m riot.Match, team int) int {
	mut n := 0
	for p in m.info.participants {
		if side_of(p) == team {
			n += p.total_damage_dealt_to_champions
		}
	}
	return n
}

fn clamp01(x f64) f64 {
	return math.max(0.0, math.min(1.0, x))
}

pub fn score_of(m riot.Match, p riot.Participant) Score {
	kills := team_kills(m, side_of(p))
	involved := p.kills + p.assists
	kp := if kills == 0 { 0.0 } else { f64(involved) / f64(kills) }
	dmg_total := team_damage(m, side_of(p))
	share := if dmg_total == 0 {
		0.0
	} else {
		f64(p.total_damage_dealt_to_champions) / f64(dmg_total)
	}
	minutes := math.max(1.0, f64(m.info.game_duration) / 60.0)
	kda := f64(p.kills + p.assists) / f64(if p.deaths == 0 { 1 } else { p.deaths })
	vision := clamp01(f64(p.vision_score) / minutes / 2.5)
	arena := is_arena(m)
	// A team of three shares its kills and damage among fewer players than one of five.
	parts := {
		Highlight.kill_participation: clamp01(kp / if arena { 1.0 } else { 0.75 })
		.damage:                      clamp01(share / if arena { 0.5 } else { 0.3 })
		.deathless:                   clamp01(kda / 8)
		.vision:                      vision
		.farm:                        if p.team_position == 'UTILITY' {
			vision
		} else {
			clamp01(f64(p.cs()) / minutes / 9)
		}
	}
	weights := if arena {
		{
			Highlight.kill_participation: 0.40
			.damage:                      0.33
			.deathless:                   0.27
		}
	} else {
		{
			Highlight.kill_participation: 0.30
			.damage:                      0.25
			.deathless:                   0.20
			.vision:                      0.15
			.farm:                        0.10
		}
	}
	mut total := 0.0
	mut best := Highlight.kill_participation
	for h, w in weights {
		total += w * parts[h]
		if parts[h] * w > parts[best] * weights[best] {
			best = h
		}
	}
	// No deaths with a real part in the fights is the line worth telling.
	if p.deaths == 0 && kp >= 0.4 {
		best = .deathless
	}
	return Score{
		puuid:     p.puuid
		value:     int(math.round(total * 100))
		kp:        kp
		kills:     kills
		involved:  involved
		dmg_share: share
		highlight: best
	}
}

// mvp is the PUUID with the best score; ties go to the winning side.
pub fn mvp(m riot.Match) string {
	mut best := ''
	mut top := -1
	mut top_win := false
	for p in m.info.participants {
		v := score_of(m, p).value
		if v > top || (v == top && p.win && !top_win) {
			best, top, top_win = p.puuid, v, p.win
		}
	}
	return best
}

// lane_opponent is the player of the other team in the same position.
pub fn lane_opponent(m riot.Match, p riot.Participant) ?riot.Participant {
	if p.team_position == '' {
		return none
	}
	for o in m.info.participants {
		if o.team_id != p.team_id && o.team_position == p.team_position {
			return o
		}
	}
	return none
}

pub fn participant(m riot.Match, puuid string) ?riot.Participant {
	for p in m.info.participants {
		if p.puuid == puuid {
			return p
		}
	}
	return none
}

// gold_lead is the blue team's gold minus the red team's, one value per timeline frame.
pub fn gold_lead(t riot.Timeline, m riot.Match) []int {
	mut team := map[int]int{} // participant ID → team
	for p in m.info.participants {
		team[p.participant_id] = p.team_id
	}
	mut out := []int{}
	for f in t.info.frames {
		mut lead := 0
		for id, pf in f.participant_frames {
			side := team[id.int()] or { 0 }
			if side == blue {
				lead += pf.total_gold
			} else if side == red {
				lead -= pf.total_gold
			}
		}
		out << lead
	}
	return out
}

pub enum ObjectiveKind {
	first_blood
	dragon
	herald
	atakhan
	baron
	tower
	nexus
}

pub struct Objective {
pub:
	kind   ObjectiveKind
	ms     int // since the start
	team   int // the team that took it
	killer int // participant ID; 0 when none
	victim int // first blood: who died
}

// objectives lists, in time order, the moments the lane shows: first blood, every dragon,
// herald, Atakhan and baron, each team's first tower, and the nexus.
pub fn objectives(t riot.Timeline, m riot.Match) []Objective {
	mut team := map[int]int{}
	for p in m.info.participants {
		team[p.participant_id] = p.team_id
	}
	mut out := []Objective{}
	mut blood := false
	mut towers := map[int]bool{}
	for f in t.info.frames {
		for e in f.events {
			if e.kind == 'CHAMPION_KILL' {
				if !blood && e.killer_id > 0 {
					blood = true
					out << Objective{
						kind:   .first_blood
						ms:     e.timestamp
						team:   team[e.killer_id] or { 0 }
						killer: e.killer_id
						victim: e.victim_id
					}
				}
			} else if e.kind == 'ELITE_MONSTER_KILL' {
				kind := match e.monster_type {
					'DRAGON' { ObjectiveKind.dragon }
					'RIFTHERALD' { ObjectiveKind.herald }
					'ATAKHAN' { ObjectiveKind.atakhan }
					'BARON_NASHOR' { ObjectiveKind.baron }
					else { continue }
				}
				out << Objective{
					kind:   kind
					ms:     e.timestamp
					team:   if e.killer_team_id != 0 {
						e.killer_team_id
					} else {
						team[e.killer_id] or { 0 }
					}
					killer: e.killer_id
				}
			} else if e.kind == 'BUILDING_KILL' && e.building_type == 'TOWER_BUILDING' {
				// teamId is the team that lost the tower.
				taker := if e.team_id == blue { red } else { blue }
				if !towers[taker] {
					towers[taker] = true
					out << Objective{
						kind:   .tower
						ms:     e.timestamp
						team:   taker
						killer: e.killer_id
					}
				}
			} else if e.kind == 'GAME_END' {
				out << Objective{
					kind: .nexus
					ms:   e.timestamp
					team: e.winning_team
				}
			}
		}
	}
	if !out.any(it.kind == .nexus) {
		for tm in m.info.teams {
			if tm.win {
				out << Objective{
					kind: .nexus
					ms:   int(m.info.game_duration * 1000)
					team: tm.team_id
				}
			}
		}
	}
	return out
}

// soul is the dragon soul a team took ('Ocean') and that team; '' when none.
pub fn soul(t riot.Timeline) (string, int) {
	for f in t.info.frames {
		for e in f.events {
			if e.kind == 'DRAGON_SOUL_GIVEN' {
				return e.name, e.team_id
			}
		}
	}
	return '', 0
}

// lead_change is how much the blue lead moved in the `minutes` after `ms`, from the frames.
pub fn lead_change(lead []int, ms int, minutes int) int {
	if lead.len == 0 {
		return 0
	}
	at := math.min(lead.len - 1, ms / 60000)
	after := math.min(lead.len - 1, at + minutes)
	return lead[after] - lead[at]
}
