module stats

import store

fn champs() []store.ChampionStat {
	mut out := []store.ChampionStat{}
	// Ten mid champions, 1 … 10, with 1,000 to 1,900 games; champion 1 wins the most.
	for i in 1 .. 11 {
		out << store.ChampionStat{
			role:     'MIDDLE'
			champion: i
			games:    1000 + 100 * (i - 1)
			wins:     (1000 + 100 * (i - 1)) * (56 - i) / 100
		}
	}
	out << store.ChampionStat{'MIDDLE', 11, 999, 700} // under the minimum: hidden
	out << store.ChampionStat{'TOP', 1, 5000, 2500}
	return out
}

fn test_role_list() {
	l := role_list(champs(), [store.BanStat{1, 300}], 20_000, 'MIDDLE')
	assert l.ranked.len == 10
	assert l.hidden == 1
	assert l.games == 14_500 + 999
	assert l.ranked[0].champion == 1
	assert l.ranked[0].tier == 0 // S+
	assert l.ranked.map(tier_names[it.tier]) == ['S+', 'S', 'S', 'S', 'A', 'A', 'A', 'B', 'B',
		'B']
	top := l.ranked[0]
	assert top.games == 1000 && top.wins == 550
	assert top.win_rate == 55.0
	assert top.pick_rate == 5.0
	assert top.ban_rate == 1.5
	// The order holds a big sample over a small one with the same win rate.
	a := score(530, 1000, 0)
	b := score(5300, 10_000, 0)
	assert b > a
	// Fewer games needed: champion 11 is ranked.
	assert role_list(champs(), [], 20_000, 'MIDDLE', champion: 900).ranked.len == 11
}

fn test_most_banned() {
	bans := [store.BanStat{1, 10}, store.BanStat{2, 300}, store.BanStat{3, 300}, store.BanStat{4, 0}]
	top := most_banned(bans, 1000, 2)
	assert top.map(it.champion) == [2, 3]
	assert top[0].ban_rate == 30.0
	assert most_banned(bans, 1000, 10).len == 3
}

fn test_best_choice() {
	choices := [
		store.ChoiceStat{'core', '1,2,3', 3000, 1500}, // the most played, 50%
		store.ChoiceStat{'core', '1,2,4', 600, 330}, // 55%, 6% of the games
		store.ChoiceStat{'core', '1,2,5', 300, 200}, // 66%, but 3% of the games
		store.ChoiceStat{'core', '9,9,9', 150, 150}, // under the minimum
		store.ChoiceStat{'boots', '3006', 4000, 2000},
	]
	best := best_choice(choices, 'core', 10_000, Minimums{}, false) or { panic('no core') }
	assert best.choice == '1,2,4'
	assert best.win_rate == 55.0 && best.share == 6.0
	popular := best_choice(choices, 'core', 10_000, Minimums{}, true) or { panic('no core') }
	assert popular.choice == '1,2,3'
	assert choice_picks(choices, 'core', 10_000, Minimums{}).len == 3
	if _ := best_choice(choices, 'skills', 10_000, Minimums{}, true) {
		assert false, 'no skills recorded'
	}
}

// Two patches with 300 and 200 games of a matchup have enough games together.
fn test_patches_add_up() {
	old := [store.PairStat{store.pair_vs, 'TOP', 266, 'TOP', 777, 300, 140},
		store.PairStat{store.pair_vs, 'TOP', 266, 'TOP', 122, 90, 40}]
	new := [store.PairStat{store.pair_vs, 'TOP', 266, 'TOP', 777, 200, 100},
		store.PairStat{store.pair_with, 'TOP', 266, 'JUNGLE', 777, 50, 20}]
	sum := add_pairs([old, new])
	assert sum == [store.PairStat{store.pair_vs, 'TOP', 266, 'TOP', 777, 500, 240}, old[1], new[1]]
	m := matchups(sum, Minimums{}, 5)
	assert m.hard.map(it.choice) == ['777'] && m.hard[0].win_rate == 48.0 && m.hidden == 2
	assert matchups(old, Minimums{}, 5).hard.len == 0 && matchups(new, Minimums{}, 5).hard.len == 0
	assert add_champions([[store.ChampionStat{'TOP', 266, 700, 300}],
		[store.ChampionStat{'JUNGLE', 266, 10, 5}, store.ChampionStat{'TOP', 266, 600, 310}]]) == [
		store.ChampionStat{'TOP', 266, 1300, 610},
		store.ChampionStat{'JUNGLE', 266, 10, 5},
	]
	assert add_pairs([]) == []
}

fn test_matchups() {
	pairs := [
		store.PairStat{store.pair_vs, 'BOTTOM', 1, 'BOTTOM', 2, 1000, 400},
		store.PairStat{store.pair_vs, 'BOTTOM', 1, 'BOTTOM', 3, 1000, 450},
		store.PairStat{store.pair_vs, 'BOTTOM', 1, 'BOTTOM', 4, 1000, 600},
		store.PairStat{store.pair_vs, 'BOTTOM', 1, 'BOTTOM', 5, 1000, 500}, // even: neither
		store.PairStat{store.pair_vs, 'BOTTOM', 1, 'BOTTOM', 6, 100, 10}, // too few
		store.PairStat{store.pair_with, 'BOTTOM', 1, 'UTILITY', 7, 500, 300},
		store.PairStat{store.pair_with, 'BOTTOM', 1, 'UTILITY', 8, 500, 250},
	]
	m := matchups(pairs, Minimums{}, 5)
	assert m.hard.map(it.choice) == ['2', '3']
	assert m.easy.map(it.choice) == ['4']
	assert m.duos.map(it.choice) == ['7', '8']
	assert m.duos[0].role == 'UTILITY' && m.duos[0].win_rate == 60.0
	assert m.hidden == 1
	assert matchups(pairs, Minimums{}, 1).hard.map(it.choice) == ['2']
}

fn test_pick_patch_and_role() {
	totals := [store.StatTotal{
		patch:   '16.24'
		bracket: 0
		matches: 1200
	}, store.StatTotal{
		patch:   '16.24'
		bracket: 5
		matches: 100
	}, store.StatTotal{
		patch:   '16.23'
		bracket: 0
		matches: 90_000
	}]
	assert (pick_patch(totals, 0) or { panic('none') }).patch == '16.23'
	assert (pick_patch(totals, 5) or { panic('none') }).patch == '16.24'
	if _ := pick_patch(totals, 7) {
		assert false
	}
	// A patch under min_patch_matches is never read next to one over it.
	assert patches_to_read(totals, 0).map(it.patch) == ['16.23']
	assert patches_to_read(totals, 5).map(it.patch) == ['16.24']
	assert patches_to_read(totals, 7).len == 0
	assert patches_to_read([
		store.StatTotal{
			patch:   '16.24'
			matches: min_patch_matches
		},
		store.StatTotal{
			patch:   '16.23'
			matches: 90_000
		},
	], 0).map(it.patch) == ['16.24', '16.23']
	assert (played_role(champs(), 1) or { '' }) == 'TOP'
	assert (played_role(champs(), 11) or { '' }) == 'MIDDLE'
	assert (played_role(champs(), 99) or { 'none' }) == 'none'
}
