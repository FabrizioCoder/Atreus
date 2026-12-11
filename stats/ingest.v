module stats

import riot
import staticdata
import store
import time

// What the statistics crawler (#54) keeps of a match: one row per player with the choices the
// aggregates group by (#55). Only full ranked Solo/Duo games on Summoner's Rift are kept: ten
// players in five roles a side, ten minutes or more, no early surrender.

pub const stat_queue = 420
pub const stat_min_seconds = 600
pub const start_window_ms = 60_000 // what is bought in the first minute is the start
const skill_keys = 'QWER'
const skill_levels = 15

// ItemKinds sorts the items of a patch for the builds: completed items and boots.
pub struct ItemKinds {
pub:
	completed map[int]bool
	boots     map[int]bool
}

// item_kinds reads a patch's items. Completed: bought on Summoner's Rift, building into
// nothing, worth 2000 gold or more, not boots, not one champion's own. Boots: upgraded boots.
pub fn item_kinds(items map[int]staticdata.Item) ItemKinds {
	mut completed := map[int]bool{}
	mut boots := map[int]bool{}
	for id, it in items {
		if !it.on_rift() || it.required_champion != '' {
			continue
		}
		if 'Boots' in it.tags {
			if it.builds_from.len > 0 {
				boots[id] = true
			}
		} else if it.builds_into.len == 0 && it.gold.total >= 2000 && 'Consumable' !in it.tags
			&& 'Trinket' !in it.tags {
			completed[id] = true
		}
	}
	return ItemKinds{
		completed: completed
		boots:     boots
	}
}

// StatGame is a match ready to store.
pub struct StatGame {
pub:
	game    store.StatMatch
	players []store.StatPlayer
}

// stat_game reads a match, and its timeline when there is one, for the statistics. `tier` is
// the tier of the player the crawler found it through. None for a game the statistics skip.
pub fn stat_game(m riot.Match, tl ?riot.Timeline, kinds ItemKinds, tier int) ?StatGame {
	info := m.info
	if info.queue_id != stat_queue || info.map_id != 11 || info.game_duration < stat_min_seconds
		|| info.participants.len != 10 {
		return none
	}
	if info.participants.any(it.game_ended_in_early_surrender) {
		return none
	}
	mut by_slot := map[string]int{} // team|role → champion
	for p in info.participants {
		key := '${p.team_id}|${p.team_position}'
		if p.team_position !in scout_roles || key in by_slot {
			return none
		}
		by_slot[key] = p.champion_id
	}
	mut bans := []int{}
	for t in info.teams {
		for b in t.bans {
			if b.champion_id > 0 {
				bans << b.champion_id
			}
		}
	}
	timeline := tl or { riot.Timeline{} }
	has_timeline := timeline.info.frames.len > 0
	mut players := []store.StatPlayer{}
	for p in info.participants {
		other := if p.team_id == 100 { 200 } else { 100 }
		mut core := ''
		mut start := ''
		mut skills := ''
		mut boots := final_boots(p, kinds)
		if has_timeline {
			c, s, b := purchases(timeline, p.participant_id, kinds)
			core = c
			start = s
			if b != '' {
				boots = b
			}
			skills = skill_order(timeline, p.participant_id)
		}
		players << store.StatPlayer{
			team:     p.team_id
			role:     p.team_position
			champion: p.champion_id
			win:      p.win
			opponent: by_slot['${other}|${p.team_position}'] or { 0 }
			runes:    rune_page(p.perks)
			shards:   '${p.perks.stat_perks.offense},${p.perks.stat_perks.flex},${p.perks.stat_perks.defense}'
			spells:   sorted_ints([p.summoner1_id, p.summoner2_id])
			core:     core
			boots:    boots
			start:    start
			skills:   skills
			priority: skill_priority(skills)
		}
	}
	return StatGame{
		game:    store.StatMatch{
			match_id: m.metadata.match_id
			platform: info.platform_id.to_lower()
			patch:    info.patch()
			tier:     tier
			game_end: time.unix_milli(if info.game_end_timestamp > 0 {
				info.game_end_timestamp
			} else {
				info.game_start_timestamp + info.game_duration * 1000
			})
			bans:     bans
			timeline: has_timeline
		}
		players: players
	}
}

fn sorted_ints(v []int) string {
	mut s := v.clone()
	s.sort()
	return s.map(it.str()).join(',')
}

// rune_page is '8000:8010,9111,9104,8299|8100:8139,8135'; '' when the page is incomplete.
fn rune_page(perks riot.Perks) string {
	mut primary := ''
	mut secondary := ''
	for st in perks.styles {
		ids := '${st.style}:' + st.selections.map(it.perk.str()).join(',')
		if st.description == 'primaryStyle' && st.selections.len == 4 {
			primary = ids
		} else if st.description == 'subStyle' && st.selections.len == 2 {
			secondary = ids
		}
	}
	return if primary != '' && secondary != '' { '${primary}|${secondary}' } else { '' }
}

fn final_boots(p riot.Participant, kinds ItemKinds) string {
	for id in p.items() {
		if kinds.boots[id] {
			return id.str()
		}
	}
	return ''
}

// purchases reads a player's buys: the first three completed items in order, what was bought
// in the first minute (sorted), and the last boots bought. An undone buy in the first minute
// takes back the last buy of the start.
fn purchases(tl riot.Timeline, participant int, kinds ItemKinds) (string, string, string) {
	mut core := []int{}
	mut start := []int{}
	mut boots := 0
	for f in tl.info.frames {
		for e in f.events {
			if e.participant_id != participant {
				continue
			}
			if e.kind == 'ITEM_UNDO' {
				if e.timestamp < start_window_ms && start.len > 0 {
					start.delete_last()
				}
				continue
			}
			if e.kind != 'ITEM_PURCHASED' {
				continue
			}
			if e.timestamp < start_window_ms {
				start << e.item_id
			}
			if kinds.boots[e.item_id] {
				boots = e.item_id
			}
			if kinds.completed[e.item_id] && e.item_id !in core && core.len < 3 {
				core << e.item_id
			}
		}
	}
	core_text := if core.len == 3 { core.map(it.str()).join(',') } else { '' }
	boots_text := if boots > 0 { boots.str() } else { '' }
	return core_text, sorted_ints(start), boots_text
}

// skill_order is the skills put in at the first 15 levels, 'QWEQQRQEQEREEWW'; '' for a game
// that ended before level 15.
fn skill_order(tl riot.Timeline, participant int) string {
	mut out := []u8{}
	for f in tl.info.frames {
		for e in f.events {
			if e.kind == 'SKILL_LEVEL_UP' && e.participant_id == participant
				&& e.level_up_type != 'EVOLVE' && e.skill_slot >= 1 && e.skill_slot <= 4 {
				out << skill_keys[e.skill_slot - 1]
			}
		}
	}
	return if out.len >= skill_levels { out[..skill_levels].bytestr() } else { '' }
}

// skill_priority is the order the basic skills were maxed, 'QEW': by the level each got its
// fifth point, then by points, then by the first point.
pub fn skill_priority(order string) string {
	if order == '' {
		return ''
	}
	mut fifth := map[u8]int{}
	mut points := map[u8]int{}
	mut first := map[u8]int{}
	for i, c in order.bytes() {
		if c == `R` {
			continue
		}
		points[c] = (points[c] or { 0 }) + 1
		if c !in first {
			first[c] = i
		}
		if points[c] == 5 {
			fifth[c] = i
		}
	}
	mut keys := [u8(`Q`), `W`, `E`].map(MaxedSkill{
		key:    it
		fifth:  fifth[it] or { 99 }
		points: points[it] or { 0 }
		first:  first[it] or { 99 }
	})
	keys.sort_with_compare(compare_maxed)
	return keys.map(it.key).bytestr()
}

struct MaxedSkill {
	key    u8
	fifth  int
	points int
	first  int
}

// compare_maxed captures nothing: V never frees what a closure captures, and this runs ten times
// per match.
fn compare_maxed(a &MaxedSkill, b &MaxedSkill) int {
	if a.fifth != b.fifth {
		return a.fifth - b.fifth
	}
	if a.points != b.points {
		return b.points - a.points
	}
	return a.first - b.first
}
