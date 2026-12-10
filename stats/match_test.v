module stats

import json2
import os
import riot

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
