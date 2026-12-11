module stats

import json2
import os
import riot
import staticdata

const fixture_matches = os.join_path(os.dir(os.dir(@FILE)), 'riot', 'fake', 'fixtures', 'asia',
	'lol', 'match', 'v5', 'matches')

fn fixture_match() (riot.Match, riot.Timeline) {
	m := json2.decode[riot.Match](os.read_file(os.join_path(fixture_matches, 'KR_1000000001.json')) or {
		panic(err)
	}) or { panic(err) }
	t := json2.decode[riot.Timeline](os.read_file(os.join_path(fixture_matches, 'KR_1000000001',
		'timeline.json')) or { panic(err) }) or { panic(err) }
	return m, t
}

fn test_scores() {
	m, _ := fixture_match()
	galio := participant(m, m.info.participants[7].puuid) or { panic('no player') }
	s := score_of(m, galio)
	assert s.kills == team_kills(m, red) && s.involved == 13
	assert s.kp == f64(13) / f64(s.kills)
	assert s.value > 0 && s.value <= 100
	for p in m.info.participants {
		v := score_of(m, p).value
		assert v >= 0 && v <= 100
	}
	best := mvp(m)
	top := score_of(m, participant(m, best) or { panic('mvp') }).value
	assert m.info.participants.all(score_of(m, it).value <= top)
	opp := lane_opponent(m, galio) or { panic('no opponent') }
	assert opp.team_position == 'MIDDLE' && opp.team_id == blue
}

fn test_timeline_facts() {
	m, t := fixture_match()
	lead := gold_lead(t, m)
	assert lead.len == t.info.frames.len
	assert lead[0] == 0 || lead[0].str().len < 4, 'even at the start'
	objs := objectives(t, m)
	kinds := objs.map(it.kind)
	assert kinds[0] == .first_blood && objs[0].ms == 162383 && objs[0].team == blue
	assert objs[0].killer == 2 && objs[0].victim == 7
	assert kinds.filter(it == .dragon).len == 2
	assert kinds.filter(it == .herald).len == 1
	assert kinds.filter(it == .tower).len == 1, 'only blue lost towers: one first tower'
	assert kinds.last() == .nexus && objs.last().team == red
	for i in 1 .. objs.len {
		assert objs[i].ms >= objs[i - 1].ms, 'in time order'
	}
	name, team := soul(t)
	assert name == 'Chemtech' && team == 0, 'the rift element, nobody has the soul'
	assert lead_change(lead, 0, 5) == lead[5] - lead[0]
	assert lead_change(lead, 10 * 60000, 100) == lead.last() - lead[10]
	assert lead_change([]int{}, 0, 3) == 0
}

// The statistics rows of a recorded game (#54): every value checked by hand against the JSON.
fn test_stat_game() {
	m, t := fixture_match()
	kinds := ItemKinds{
		completed: {
			3032: true
			6675: true
			2523: true
			3078: true
			3004: true
		}
		boots:     {
			3047: true
			3006: true
		}
	}
	g := stat_game(m, t, kinds, 5) or { panic('a full ranked game is kept') }
	assert g.game.match_id == 'KR_1000000001' && g.game.platform == 'kr' && g.game.patch == '16.20'
	assert g.game.tier == 5 && g.game.timeline
	assert g.game.bans == [76, 111, 157, 64, 78, 117], 'no ban (-1) is left out'
	assert g.players.len == 10
	tris := g.players.filter(it.champion == 18)[0]
	assert tris.team == 200 && tris.role == 'BOTTOM' && tris.win && tris.opponent == 42
	assert tris.runes == '8000:8008,9111,9103,8017|8300:8321,8347'
	assert tris.shards == '5005,5008,5011'
	assert tris.spells == '3,4'
	assert tris.core == '3032,6675,2523', 'the first three completed items, in order'
	assert tris.start == '1086,2003,2003'
	assert tris.boots == '3047'
	assert tris.skills == '' && tris.priority == '', 'level 11 at 17 minutes: no skill order'
	// Only two completed items: no core path, and no boots bought.
	cait := g.players.filter(it.champion == 42)[0]
	assert cait.core == '' && cait.boots == '' && cait.opponent == 18 && !cait.win
	// Without the timeline: no order, start or skills; boots from the final items.
	plain := stat_game(m, none, kinds, 5) or { panic('kept') }
	assert !plain.game.timeline
	p9 := plain.players.filter(it.champion == 18)[0]
	assert p9.core == '' && p9.start == '' && p9.boots == '' && p9.runes == tris.runes
	// Other queues, short games and missing roles are skipped.
	assert !kept(stat_game(riot.Match{
		...m
		info: riot.MatchInfo{
			...m.info
			queue_id: 440
		}
	}, t, kinds, 5))
	assert !kept(stat_game(riot.Match{
		...m
		info: riot.MatchInfo{
			...m.info
			game_duration: 540
		}
	}, t, kinds, 5))
	mut odd := m.info.participants.clone()
	odd[0] = riot.Participant{
		...odd[0]
		team_position: 'JUNGLE'
	}
	assert !kept(stat_game(riot.Match{
		...m
		info: riot.MatchInfo{
			...m.info
			participants: odd
		}
	}, t, kinds, 5))
}

fn test_skill_priority() {
	assert skill_priority('QWEQQRQEQEREEWW') == 'QEW'
	assert skill_priority('QEWEEREQEQRQQWW') == 'EQW'
	assert skill_priority('') == ''
	// Nothing maxed yet: by points, then the first point.
	assert skill_priority('QWEWQW') == 'WQE'
}

fn test_item_kinds() {
	rift := {
		'11': true
	}
	items := {
		3031: staticdata.Item{
			gold: staticdata.ItemGold{
				total:       3450
				purchasable: true
			}
			maps: rift
		}
		1038: staticdata.Item{
			gold:        staticdata.ItemGold{
				total:       1300
				purchasable: true
			}
			builds_into: ['3031']
			maps:        rift
		}
		3006: staticdata.Item{
			gold:        staticdata.ItemGold{
				total:       1100
				purchasable: true
			}
			builds_from: ['1001']
			tags:        ['Boots']
			maps:        rift
		}
		1001: staticdata.Item{
			gold: staticdata.ItemGold{
				total:       300
				purchasable: true
			}
			tags: ['Boots']
			maps: rift
		}
		7050: staticdata.Item{
			gold:              staticdata.ItemGold{
				total:       3000
				purchasable: true
			}
			required_champion: 'Gangplank'
			maps:              rift
		}
	}
	k := item_kinds(items)
	assert k.completed.keys() == [3031]
	assert k.boots.keys() == [3006]
}

fn kept(g ?StatGame) bool {
	if _ := g {
		return true
	}
	return false
}

// V never frees what a closure captures, so nothing that runs for every crawled match may use one:
// in production the worker kept growing until this was fixed.
fn test_a_crawled_match_leaves_nothing_in_memory() {
	m, t := fixture_match()
	read := fn (m riot.Match, t riot.Timeline, times int) {
		for _ in 0 .. times {
			g := stat_game(m, t, ItemKinds{}, 5) or { panic('kept') }
			assert g.players.len == 10
			assert skill_priority('QWEQQRQEQEREEWW') == 'QEW'
		}
	}
	read(m, t, 100)
	before := memory_in_use()
	read(m, t, 2000)
	grown := memory_in_use() - before
	assert grown < 200_000, '${grown} bytes kept by 2000 matches'
}

fn memory_in_use() i64 {
	gc_collect()
	h := gc_heap_usage()
	return i64(h.heap_size) - i64(h.free_bytes)
}
