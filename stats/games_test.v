module stats

import math
import riot
import store
import time

fn sample_match(id string, end_ms i64, minutes int, puuid string, champion int, win bool, kills int, deaths int, assists int, cs int, position string) riot.Match {
	return riot.Match{
		metadata: riot.MatchMetadata{
			match_id: id
		}
		info:     riot.MatchInfo{
			game_end_timestamp: end_ms
			game_duration:      minutes * 60
			queue_id:           420
			participants:       [
				riot.Participant{
					puuid:       'someone-else'
					champion_id: 1
					win:         !win
				},
				riot.Participant{
					puuid:                puuid
					champion_id:          champion
					champion_name:        'C${champion}'
					team_position:        position
					win:                  win
					kills:                kills
					deaths:               deaths
					assists:              assists
					total_minions_killed: cs
				},
			]
		}
	}
}

fn test_games_of_orders_newest_first_and_drops_remakes() {
	remake := riot.Match{
		metadata: riot.MatchMetadata{
			match_id: 'LA1_3'
		}
		info:     riot.MatchInfo{
			game_end_timestamp: 3000
			end_of_game_result: 'Abort_Unexpected'
			participants:       [riot.Participant{
				puuid: 'me'
			}]
		}
	}
	games := games_of('me', [
		sample_match('LA1_1', 1000, 30, 'me', 103, true, 5, 2, 7, 200, 'MIDDLE'),
		remake,
		sample_match('LA1_2', 2000, 25, 'me', 103, false, 1, 6, 3, 150, 'MIDDLE'),
		sample_match('LA1_4', 4000, 20, 'not-me', 7, true, 0, 0, 0, 0, 'TOP'),
	])
	assert games.map(it.match_id) == ['LA1_2', 'LA1_1']
	assert games[1].cs == 200
	assert games[1].minutes == 30
}

fn test_form_record_and_streak() {
	results := [true, true, false, true, false, false, true, true, true, false, true]
	assert form([]Game{len: 3, init: Game{
		win: index != 1
	}}, 10) == [true, false, true]
	r := record(results[..10])
	assert r.wins == 6 && r.losses == 4
	s := streak(results)
	assert s.win && s.count == 2
	assert streak([false, false, false]).count == 3
	assert streak([]bool{}).count == 0
}

fn test_champion_lines_aggregate_and_sort() {
	games := games_of('me', [
		sample_match('a', 5000, 30, 'me', 103, true, 10, 0, 5, 240, 'MIDDLE'),
		sample_match('b', 4000, 30, 'me', 103, false, 2, 4, 6, 210, 'MIDDLE'),
		sample_match('c', 3000, 20, 'me', 7, true, 4, 2, 2, 100, 'MIDDLE'),
		sample_match('d', 2000, 20, 'me', 99, true, 4, 2, 2, 100, 'UTILITY'),
	])
	lines := champion_lines(games)
	assert lines.map(it.champion) == [103, 7, 99] // most games, then most recent on a tie
	ahri := lines[0]
	assert ahri.games == 2 && ahri.wins == 1
	assert ahri.winrate() == 0.5
	assert ahri.kda() == f64(10 + 5 + 2 + 6) / 4
	assert ahri.cs_per_min() == 450.0 / 60
	perfect := lines[1]
	assert perfect.kda() == 3.0
	assert main_role(games) == 'MIDDLE'
	assert main_role([]Game{}) == ''
}

fn test_ladder_values_and_floors() {
	t, d := ladder_tier(2150)
	assert t == 'EMERALD' && d == 'III'
	t2, d2 := ladder_tier(3100)
	assert t2 == 'MASTER' && d2 == ''
	t3, d3 := ladder_tier(0)
	assert t3 == 'IRON' && d3 == 'IV'
	assert ladder_value('IRON', 'IV', 0)? == 0
	assert ladder_value('EMERALD', 'III', 0)? == 2100
	assert ladder_value('emerald', 'II', 67)? == 2267
	assert ladder_value('DIAMOND', 'I', 99)? == 2799
	assert ladder_value('MASTER', 'I', 0)? == apex_floor
	assert ladder_value('CHALLENGER', 'I', 1200)? == apex_floor + 1200
	assert ladder_value('UNRANKED', '', 0) == none
	fl := floors(2120, 2334, 6)
	assert fl.map('${it.tier}${it.division}') == ['EMERALD3', 'EMERALD2', 'EMERALD1']
	assert fl[0].value == 2100
	top := floors(2750, 2900, 6)
	assert top.map('${it.tier}${it.division}') == ['DIAMOND1', 'MASTER0']
	assert floors(0, 2700, 3).len == 3
	assert floors(10, 5, 3).len == 0
}

fn test_lp_deltas_and_sessions() {
	t0 := time.unix(1_700_000_000)
	game := fn [t0] (id string, minute int, queue int) Game {
		return Game{
			match_id: id
			queue:    queue
			ended:    t0.add(minute * time.minute)
			seconds:  25 * 60
		}
	}
	snap := fn [t0] (minute int, div string, lp int) store.LpSnapshot {
		return store.LpSnapshot{
			taken_at: t0.add(minute * time.minute)
			tier:     'GOLD'
			division: div
			lp:       lp
		}
	}
	// Newest first: two games between the same pair of snapshots have no known delta.
	games := [game('d', 200, 420), game('c', 120, 420), game('b', 90, 420), game('a', 30, 420),
		game('x', 100, 450)]
	snaps := [snap(0, 'II', 80), snap(40, 'I', 1), snap(150, 'I', 40), snap(210, 'I', 22)]
	deltas := lp_deltas(games, snaps, 420)
	assert deltas['a'] == 21, 'promotion counts across the division'
	assert 'b' !in deltas && 'c' !in deltas
	assert deltas['d'] == -18
	assert 'x' !in deltas
	assert lp_deltas(games, []store.LpSnapshot{}, 420).len == 0
	// Gaps between one game's end and the next one's start: a→b 35 min, b→c 5 min, c→d 55 min.
	assert session_games(games[..4], time.hour).map(it.match_id) == ['d', 'c', 'b', 'a']
	assert session_games(games[..4], 40 * time.minute).map(it.match_id) == ['d']
	assert session_games(games[1..4], 30 * time.minute).map(it.match_id) == ['c', 'b']
	assert session_games(games[..4], 30 * time.minute).map(it.match_id) == ['d']
	assert session_games([]Game{}, time.hour).len == 0
}

fn cmp_game(id string, team int, win bool, position string) Game {
	return Game{
		match_id: id
		team:     team
		win:      win
		position: position
		kills:    5
		deaths:   2
		assists:  3
		cs:       150
		vision:   20
		damage:   15000
		minutes:  25
		ended:    time.unix(1_800_000_000 + id.len)
	}
}

fn test_compare_totals_and_meetings() {
	a := [cmp_game('m1', 100, true, 'MIDDLE'), cmp_game('m22', 100, false, 'MIDDLE'),
		cmp_game('m333', 200, true, 'TOP'), cmp_game('m4444', 100, true, '')]
	b := [cmp_game('m1', 200, false, 'JUNGLE'), cmp_game('m22', 100, false, 'JUNGLE'),
		cmp_game('m333', 100, false, 'JUNGLE'), cmp_game('x', 100, true, 'JUNGLE')]
	t := totals(a)
	assert t.games == 4 && t.wins == 3 && t.winrate() == 0.75
	assert t.kda() == 4.0
	assert t.per_min(t.cs) == 6.0 && t.per_min(t.damage) == 600.0
	ms := meetings(a, b)
	assert ms.len == 3
	assert ms[0].a.match_id == 'm333', 'newest first'
	h := head_to_head(ms)
	assert h.a_wins == 2 && h.b_wins == 0
	assert h.together.wins == 0 && h.together.losses == 1
	shares := role_shares(a)
	assert shares['MIDDLE'] == 0.5 && shares['TOP'] == 0.25 && shares[''] == 0.25
	assert role_shares([]Game{}).len == 0
}

fn test_rank_moves() {
	assert rank_step('IRON', 'IV')? == 0 && rank_step('DIAMOND', 'I')? == 27
	assert rank_step('CHALLENGER', 'I')? == 30 && rank_step('', '') == none
	assert rank_move('EMERALD', 'I', 'DIAMOND', 'IV', 0, -1) == .promotion
	assert rank_move('GOLD', 'II', 'GOLD', 'I', 12, -1) == .promotion
	assert rank_move('DIAMOND', 'IV', 'EMERALD', 'I', 75, -1) == .demotion
	assert rank_move('', '', 'SILVER', 'III', 40, -1) == .placement
	// A series in progress, or LP within a division: nothing.
	assert rank_move('GOLD', 'I', 'GOLD', 'I', 100, -1) == .none
	assert rank_move('MASTER', 'I', 'GRANDMASTER', 'I', 210, -1) == .promotion
	// Apex: a new hundred above the best so far, not a return to it.
	assert rank_move('MASTER', 'I', 'MASTER', 'I', 312, 287) == .peak
	assert rank_move('MASTER', 'I', 'MASTER', 'I', 290, 287) == .none
	assert rank_move('MASTER', 'I', 'MASTER', 'I', 312, 340) == .none
	assert rank_move('MASTER', 'I', 'MASTER', 'I', 60, 20) == .none
	// Unranked after (a reset): nothing to announce.
	assert rank_move('GOLD', 'I', '', '', 0, -1) == .none
}

fn bs(tier string, division string, lp int, wins int, losses int) BoardStanding {
	return BoardStanding{tier, division, lp, wins, losses}
}

fn test_leaderboards() {
	players := [
		BoardPlayer{'a', 'Ana', bs('EMERALD', 'II', 40, 30, 20), bs('EMERALD', 'III', 80, 25, 18)},
		BoardPlayer{'b', 'beto', bs('DIAMOND', 'IV', 0, 40, 30), bs('EMERALD', 'I', 90, 35, 29)},
		BoardPlayer{'c', 'Caro', bs('EMERALD', 'II', 40, 8, 1), none},
		BoardPlayer{'d', 'Dani', bs('', '', 0, 0, 0), none},
		BoardPlayer{'e', 'Eva', bs('MASTER', 'I', 120, 60, 50), bs('MASTER', 'I', 200, 50, 45)},
	]
	rows, left := rank_board(players, .rank)
	assert rows.map(it.player.name) == ['Eva', 'beto', 'Ana', 'Caro']
	// Ana and Caro tie: the same place, and nobody is fourth.
	assert rows.map(it.position) == [1, 2, 3, 3]
	assert left == 1, 'unranked Dani is left off'
	// A week ago: Eva 1st, beto 2nd, Ana 3rd; Caro had no place.
	assert rows[0].moved? == 0 && rows[2].moved? == 0
	assert rows[3].moved == none
	// Win rate needs ten games: Caro's 8-1 does not count.
	wr, wr_left := rank_board(players, .winrate)
	assert wr.map(it.player.name) == ['Ana', 'beto', 'Eva'] && wr_left == 2
	// Games this week, from the record a week ago; no movement on this board.
	games, _ := rank_board(players, .games)
	assert games.map(it.player.name) == ['Eva', 'Ana', 'beto'], games.map(it.player.name).str()
	assert games.map(int(it.score)) == [15, 7, 6] && games.all(it.moved == none)
	// Someone who climbed past another moves up, the other down.
	swap := [
		BoardPlayer{'x', 'X', bs('GOLD', 'I', 10, 10, 10), bs('GOLD', 'II', 10, 5, 5)},
		BoardPlayer{'y', 'Y', bs('GOLD', 'II', 50, 10, 10), bs('GOLD', 'I', 50, 5, 5)},
	]
	moved, _ := rank_board(swap, .rank)
	assert moved[0].player.name == 'X' && moved[0].moved? == 1 && moved[1].moved? == -1
}

fn rg(minute int, win bool, k int, d int, a int, champion int) RecapGame {
	return RecapGame{
		ended:    time.unix(1_765_000_000 + minute * 60)
		win:      win
		kills:    k
		deaths:   d
		assists:  a
		champion: champion
	}
}

fn test_recaps() {
	players := [
		RecapPlayer{
			key:   'a'
			name:  'Sombra'
			games: [rg(1, true, 10, 2, 5, 103), rg(40, true, 3, 3, 3, 103), rg(80, true, 5, 1, 0, 1)]
			lp:    142
		},
		RecapPlayer{
			key:   'b'
			name:  'Hachazo'
			// Four losses in a row out of order, then a win: the streak is four.
			games: [rg(30, false, 1, 5, 1, 122), rg(10, false, 0, 4, 2, 122),
				rg(20, false, 2, 6, 0, 122), rg(5, false, 1, 1, 1, 122), rg(50, true, 9, 0, 9, 122)]
			lp:    -64
		},
		RecapPlayer{
			key:   'c'
			name:  'Pólvora'
			games: [rg(3, true, 30, 0, 30, 222)] // a great KDA, but one game
			lp:    0
		},
		RecapPlayer{
			key:  'd'
			name: 'Sin rango'
			// No snapshot in the period: not in the race.
		},
		RecapPlayer{
			key:   'e'
			name:  'Farol'
			games: [rg(7, true, 1, 1, 1, 412), rg(8, false, 1, 1, 1, 412), rg(9, true, 1, 1, 1, 412)]
			lp:    96
		},
	]
	r := recap(players)
	assert r.games == 12
	climber := r.climber or { panic('a climber') }
	assert climber.name == 'Sombra' && climber.value == 142 && climber.champion == 103
	most := r.most_games or { panic('most games') }
	assert most.name == 'Hachazo' && most.value == 5 && most.champion == 122
	kda := r.best_kda or { panic('best kda') }
	assert kda.name == 'Sombra' && kda.value == (18.0 + 8) / 6, 'Pólvora played one game'
	tilter := r.tilter or { panic('a tilter') }
	assert tilter.name == 'Hachazo' && tilter.value == 4
	assert r.race.map('${it.name}:${it.lp}') == ['Sombra:142', 'Farol:96', 'Pólvora:0', 'Hachazo:-64']
	// Nobody climbed or tilted: no award.
	calm := recap([RecapPlayer{
		key:   'x'
		name:  'X'
		games: [rg(1, true, 1, 1, 1, 1)]
		lp:    -3
	}])
	assert calm.climber == none && calm.tilter == none && calm.best_kda == none
	assert main_champion([rg(1, true, 0, 0, 0, 5), rg(2, true, 0, 0, 0, 7)]) == 7, 'ties: the latest'
	rows := [RaceRow{'a', 9, 0}, RaceRow{'b', 8, 0}, RaceRow{'c', 7, 0}, RaceRow{'d', 6, 0},
		RaceRow{'e', -1, 0}, RaceRow{'f', -2, 0}, RaceRow{'g', -3, 0}]
	assert race_rows(rows, 5).map(it.name) == ['a', 'b', 'c', 'f', 'g'], 'the biggest losses stay'
	assert race_rows(rows, 9).len == 7
	assert lp_moved('EMERALD', 'II', 80, 'EMERALD', 'I', 10) or { 0 } == 30
	assert lp_moved('', '', 0, 'EMERALD', 'I', 10) == none
}

fn test_lp_history() {
	t0 := time.unix(1_765_000_000)
	snap := fn [t0] (day int, tier string, division string, lp int, games int) store.LpSnapshot {
		return store.LpSnapshot{
			taken_at: t0.add_days(day)
			tier:     tier
			division: division
			lp:       lp
			wins:     games
			losses:   10
		}
	}
	h := lp_history([snap(0, 'PLATINUM', 'I', 80, 20), snap(1, 'EMERALD', 'IV', 10, 22),
		snap(2, 'EMERALD', 'III', 30, 25), snap(3, '', '', 0, 25), snap(4, 'EMERALD', 'IV', 90, 27),
		snap(5, 'DIAMOND', 'IV', 0, 30), snap(6, 'EMERALD', 'I', 60, 31)])
	assert h.points.len == 6, 'unranked left out'
	assert h.net == (5 * 400 + 360) - (4 * 400 + 380)
	assert h.points[h.peak].tier == 'DIAMOND'
	assert h.games == 11
	assert h.promotions == [1, 4], 'tiers only, not divisions'
	assert lp_history([]).points.len == 0
	// A demotion and back: both promotions count; the peak is the latest equal high.
	again := lp_history([snap(0, 'GOLD', 'I', 50, 1), snap(1, 'SILVER', 'I', 90, 2),
		snap(2, 'GOLD', 'I', 50, 3)])
	assert again.promotions == [2] && again.peak == 2 && again.net == 0
}

fn sg(champion int, win bool, kills int, position string) Game {
	return Game{
		champion: champion
		win:      win
		kills:    kills
		position: position
	}
}

fn test_scout() {
	// Newest first: three wins on 64 and 11, then a long pool of 64.
	mut lee := [sg(64, true, 5, 'JUNGLE'), sg(11, true, 3, 'JUNGLE'), sg(64, true, 4, 'JUNGLE')]
	for i in 0 .. 9 {
		lee << sg(64, i % 3 != 0, 4, if i == 0 { 'TOP' } else { 'JUNGLE' })
	}
	r := scout_read(lee)
	assert r.games == 12 && r.role == 'JUNGLE'
	assert r.pool.map('${it.champion}:${it.games}') == ['64:11', '11:1']
	assert r.tag == .one_trick, '11 of 12 on Lee Sin'
	assert r.streak == 3 && r.streak_champion == 64
	hot := scout_read([sg(1, true, 2, 'MIDDLE'), sg(2, true, 2, 'MIDDLE'), sg(3, true, 2, 'MIDDLE'),
		sg(1, false, 2, 'MIDDLE')])
	assert hot.tag == .streak && hot.streak == 3
	assert hot.pool.map(it.champion) == [1, 2, 3], 'ties: the latest played first'
	wild := scout_read([sg(5, false, 12, 'BOTTOM'), sg(6, true, 9, 'BOTTOM')])
	assert wild.tag == .aggressive && wild.kills == 10.5
	calm := scout_read([sg(5, false, 1, 'UTILITY'), sg(6, true, 2, 'UTILITY')])
	assert calm.tag == .no
	assert scout_read([]).pool.len == 0
	bans := suggest_bans([calm, hot, ScoutRead{}, r, wild], 3)
	assert bans.map('${it.player}:${it.champion}:${it.reason}') == ['3:64:one_trick', '1:1:streak',
		'0:5:main'], 'one-trick, streak, then mains by games'
	// One champion is banned once, even when two players lean on it.
	assert suggest_bans([r, r], 3).len == 1
}

fn test_balance() {
	mut players := []TeamPlayer{}
	for i in 0 .. 10 {
		players << TeamPlayer{
			score: 2000 - 100 * i
		}
	}
	splits := balance(players, 5)
	assert splits.len == 5
	best := splits[0]
	assert best.teams.len == 2 && best.teams[0].len == 5 && best.teams[1].len == 5
	assert 0 in best.teams[0], 'the first player is always on team 1'
	assert math.abs(best.totals[0] - best.totals[1]) == 100, 'the closest totals: 7,800 and 7,700'
	assert best.satisfied() == 10 && best.off.len == 0
	for i in 1 .. splits.len {
		assert splits[i].cost >= splits[i - 1].cost
		assert splits[i].mask != splits[i - 1].mask
	}
	// The same input gives the same teams.
	again := balance(players, 5)
	assert again.map(it.mask) == splits.map(it.mask)
	assert again.map(it.roles) == splits.map(it.roles)
	assert balance(players[..9], 5).len == 0
	assert balance(players, 0).len == 0
}

fn test_balance_roles() {
	mut players := []TeamPlayer{}
	for i in 0 .. 10 {
		players << TeamPlayer{
			score: 1500
		}
	}
	// Two ADCs end up on opposite teams, both at ADC; three who only play top cannot all.
	players[1] = TeamPlayer{1500, ['BOTTOM']}
	players[2] = TeamPlayer{1500, ['BOTTOM']}
	players[3] = TeamPlayer{1500, ['TOP']}
	players[4] = TeamPlayer{1500, ['TOP']}
	players[5] = TeamPlayer{1500, ['TOP']}
	players[6] = TeamPlayer{1500, ['UTILITY', 'MIDDLE']}
	best := balance(players, 3)[0]
	assert best.roles[1] == 'BOTTOM' && best.roles[2] == 'BOTTOM'
	assert (best.mask & 0b110) in [0b010, 0b100], 'the ADCs are split'
	assert best.roles[6] == 'UTILITY'
	assert best.off.len == 1 && best.off[0] in [3, 4, 5]
	assert best.satisfied() == 9
	assert best.percent() == 0
	// A team gives out each role once.
	for team in best.teams {
		assert team.map(best.roles[it]) == scout_roles
	}
}

fn test_team_score() {
	assert team_score(2000, 10, 10, 10) == 2200
	assert team_score(2000, 0, 10, 10) == 1800
	assert team_score(2000, 5, 5, 10) == 2100, 'five games weigh half'
	assert team_score(2000, 0, 0, 10) == 2000
}

// arena_match is an Arena game as match-v5 sends it: `teams` subteams of `size`, listed out of
// order, with the top half in team 100. Player 'p<subteam>-<n>'; subteam n finishes n-th.
fn arena_match(queue int, teams int, size int) riot.Match {
	mut players := []riot.Participant{}
	for n in 0 .. size {
		for t := teams; t >= 1; t-- {
			players << riot.Participant{
				participant_id:                  players.len + 1
				puuid:                           'p${t}-${n}'
				champion_id:                     t * 10 + n
				team_id:                         if t <= teams / 2 { blue } else { red }
				win:                             t <= teams / 2
				player_subteam_id:               t
				placement:                       t
				kills:                           4
				assists:                         6
				deaths:                          5
				total_damage_dealt_to_champions: 10000 * (n + 1)
			}
		}
	}
	return riot.Match{
		metadata: riot.MatchMetadata{
			match_id: 'LA2_1'
		}
		info:     riot.MatchInfo{
			game_mode:     'CHERRY'
			queue_id:      queue
			game_duration: 1500
			participants:  players
		}
	}
}

// Arena went from duos to teams of three in new queues. Its team is the subteam, not the half of
// the lobby that Riot puts in team 100.
fn test_arena_teams() {
	for queue in [1750, 1740, 1799] {
		m := arena_match(queue, 6, 3)
		assert is_arena(m), 'queue ${queue}'
		g := games_of('p4-1', [m])[0]
		assert g.is_arena() && g.placement == 4 && g.team == 4
		assert g.mates == [40, 42], g.mates.str()
		s := score_of(m, participant(m, 'p4-1') or { panic('no player') })
		assert s.kills == 12 && s.involved == 10, 'the kills of three players, not of nine'
		assert math.abs(s.dmg_share - 1.0 / 3.0) < 0.001
		assert s.highlight !in [.vision, .farm]
	}
	duo := games_of('p8-0', [arena_match(1700, 8, 2)])[0]
	assert duo.mates == [81] && duo.placement == 8
	ranked := sample_match('LA1_1', 1000, 30, 'me', 103, true, 5, 2, 7, 200, 'MIDDLE')
	assert !is_arena(ranked) && games_of('me', [ranked])[0].mates.len == 0
}

// Arena has no wards and no minions, so a perfect game there still reaches 100.
fn test_arena_score_is_out_of_100() {
	m := riot.Match{
		info: riot.MatchInfo{
			game_mode:     'CHERRY'
			game_duration: 1500
			participants:  [
				riot.Participant{
					puuid:                           'a'
					player_subteam_id:               1
					kills:                           10
					assists:                         10
					total_damage_dealt_to_champions: 60000
				},
				riot.Participant{
					puuid:                           'b'
					player_subteam_id:               1
					kills:                           10
					assists:                         10
					total_damage_dealt_to_champions: 60000
				},
			]
		}
	}
	assert score_of(m, m.info.participants[0]).value == 100
}

fn rv(key string, g Game) Rival {
	return Rival{
		key:  key
		name: key
		game: g
	}
}

fn test_moments() {
	mid := cmp_game('m1', 100, true, 'MIDDLE')
	top := cmp_game('m1', 200, false, 'TOP')
	// Alone, or with nobody else who met: nothing.
	assert moment([]Rival{}) == none
	assert moment([rv('a', mid)]) == none
	// Opposing teams: the winner first; the same position makes it a lane, whoever did more.
	b := moment([rv('b', top), rv('a', mid)])?
	assert b.kind == .beat && b.versus()
	assert b.left.map(it.key) == ['a'] && b.right.map(it.key) == ['b']
	l := moment([rv('t', Game{ ...top, damage: 90000 }), rv('b', Game{
		...top
		position: 'MIDDLE'
	}), rv('a', mid)])?
	assert l.kind == .lane && l.left[0].key == 'a'
	assert l.right.map(it.key) == ['b', 't'], 'the one who was in the lane leads'
	// One team.
	adc := Game{
		...mid
		position: 'BOTTOM'
		damage:   31000
	}
	assert moment([rv('a', mid), rv('b', adc)])?.kind == .won
	lost := Game{
		...mid
		win: false
	}
	assert moment([rv('a', lost), rv('b', lost)])?.kind == .lost
	// Carried: twice the damage and a hard game for the other; never with a support in it.
	hard := Game{
		...mid
		kills:   1
		deaths:  9
		assists: 4
		damage:  9000
	}
	c := moment([rv('b', hard), rv('a', adc)])?
	assert c.kind == .carried && c.left.map(it.key) == ['a', 'b']
	assert moment([rv('b', Game{ ...hard, position: 'UTILITY' }), rv('a', adc)])?.kind == .won
	assert moment([rv('b', hard), rv('a', adc), rv('c', mid)])?.kind == .won, 'only a duo'
	// Bots beat nobody. Arena counts one subteam, and not games stored without it.
	assert moment([rv('a', Game{ ...mid, queue: 850 }), rv('b', Game{ ...adc, queue: 850 })]) == none
	arena := Game{
		...mid
		queue: 1750
		team:  3
	}
	ar := moment([rv('a', arena), rv('b', arena), rv('c', Game{ ...arena, team: 5, win: false })])?
	assert ar.kind == .won && ar.left.len == 2
	old := Game{
		...arena
		team: 100
	}
	assert moment([rv('a', old), rv('b', old)]) == none
	assert meetings([arena], [Game{ ...arena, team: 5 }]).len == 0
	assert meetings([arena], [arena]).len == 1 && meetings([old], [old]).len == 0
}

fn test_squad_and_pair_of_the_week() {
	game := fn (id string, team int, win bool, at int) Game {
		return Game{
			...cmp_game(id, team, win, 'MIDDLE')
			ended: time.unix(1_800_000_000 + at)
		}
	}
	a := [game('1', 100, true, 1), game('2', 100, false, 2), game('3', 100, true, 3),
		game('4', 200, true, 4)]
	b := [game('1', 100, true, 1), game('2', 100, false, 2), game('3', 200, false, 3),
		game('4', 100, false, 4)]
	c := [game('1', 100, true, 1), game('9', 100, true, 9)]
	assert squad([a, b]).map(it.match_id) == ['2', '1'], 'newest first, one team only'
	assert squad([a, b, c]).map(it.match_id) == ['1']
	assert squad([][]Game{}).len == 0

	of := fn (name string, games []Game) RivalGames {
		return RivalGames{
			key:   name
			name:  name
			games: games
		}
	}
	// `a` beat `b` twice: the winner goes first, whatever the order.
	p := pair_of_the_week([of('b', b), of('a', a), of('c', c)])?
	assert p.versus && p.a.name == 'a' && p.b.name == 'b'
	assert p.against == Record{2, 0}
	// Nobody faced anybody twice: the duo with most games, three or more.
	duo := [game('5', 100, true, 5), game('6', 100, true, 6), game('7', 100, false, 7)]
	d := pair_of_the_week([of('x', duo), of('y', duo), of('c', c)])?
	assert !d.versus && d.as_duo == Record{2, 1}
	assert pair_of_the_week([of('x', duo[..2]), of('y', duo[..2])]) == none
	// With as many games, the closer rivalry is the hotter one.
	even_x := [game('8', 100, true, 8), game('9', 100, false, 9)]
	even_y := [game('8', 200, false, 8), game('9', 200, true, 9)]
	e := pair_of_the_week([of('a', a), of('b', b), of('x', even_x), of('y', even_y)])?
	assert e.a.name == 'x' && e.b.name == 'y' && e.against == Record{1, 1}
}
