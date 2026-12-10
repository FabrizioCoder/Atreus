module stats

// /scout (#50): what a team's recent games say about each player, and which champions to ban.

pub enum ScoutTag {
	no
	one_trick  // most games on one champion
	streak     // winning now
	aggressive // many kills a game
}

pub struct ChampionCount {
pub:
	champion int
	games    int
	wins     int
}

pub struct ScoutRead {
pub:
	role            string          // the position played most; '' without Summoner's Rift games
	pool            []ChampionCount // most played first, at most 3
	games           int
	wins            int
	streak          int // wins in a row up to the latest game
	streak_champion int // the champion played most in that streak
	kills           f64 // a game
	tag             ScoutTag
}

pub const scout_one_trick_share = 0.6 // of the games on one champion
pub const scout_one_trick_games = 8
pub const scout_streak = 3 // wins in a row
pub const scout_aggressive_kills = 8.0 // a game
pub const scout_roles = ['TOP', 'JUNGLE', 'MIDDLE', 'BOTTOM', 'UTILITY']

fn counts(games []Game) []ChampionCount {
	mut by := map[int]ChampionCount{}
	mut order := []int{}
	for g in games {
		c := by[g.champion] or {
			order << g.champion
			ChampionCount{
				champion: g.champion
			}
		}
		by[g.champion] = ChampionCount{
			champion: g.champion
			games:    c.games + 1
			wins:     c.wins + if g.win { 1 } else { 0 }
		}
	}
	mut out := order.map(by[it])
	// Most games first; among equals, the one played most recently (games are newest first).
	out.sort_with_compare(fn [order] (a &ChampionCount, b &ChampionCount) int {
		if a.games != b.games {
			return if a.games > b.games { -1 } else { 1 }
		}
		return order.index(a.champion) - order.index(b.champion)
	})
	return out
}

// scout_read reads a player's recent games, newest first.
pub fn scout_read(games []Game) ScoutRead {
	if games.len == 0 {
		return ScoutRead{}
	}
	all := counts(games)
	mut roles := map[string]int{}
	mut wins := 0
	mut kills := 0
	for g in games {
		if g.position != '' {
			roles[g.position]++
		}
		if g.win {
			wins++
		}
		kills += g.kills
	}
	mut role := ''
	for r in scout_roles {
		if roles[r] > roles[role] {
			role = r
		}
	}
	mut streak := 0
	for g in games {
		if !g.win {
			break
		}
		streak++
	}
	per_game := f64(kills) / games.len
	top := all[0]
	tag := if games.len >= scout_one_trick_games
		&& f64(top.games) / games.len >= scout_one_trick_share {
		ScoutTag.one_trick
	} else if streak >= scout_streak {
		ScoutTag.streak
	} else if per_game >= scout_aggressive_kills {
		ScoutTag.aggressive
	} else {
		ScoutTag.no
	}
	return ScoutRead{
		role:            role
		pool:            if all.len > 3 { all[..3] } else { all }
		games:           games.len
		wins:            wins
		streak:          streak
		streak_champion: if streak > 0 { counts(games[..streak])[0].champion } else { 0 }
		kills:           per_game
		tag:             tag
	}
}

pub enum BanReason {
	one_trick // '140 games, 62%'
	streak    // 'on a 6-win streak'
	main      // 'their main pick'
}

pub struct BanPick {
pub:
	player   int // the index in the reads
	champion int
	reason   BanReason
	games    int
	wins     int
	streak   int
}

// suggest_bans picks up to `max` champions, one each from different players: one-tricks
// first, then players on a streak, then the rest by games and win rate on their main pick.
pub fn suggest_bans(reads []ScoutRead, max int) []BanPick {
	mut picks := []BanPick{}
	for i, r in reads {
		if r.pool.len == 0 {
			continue
		}
		main := r.pool[0]
		picks << match r.tag {
			.one_trick {
				BanPick{i, main.champion, .one_trick, main.games, main.wins, 0}
			}
			.streak {
				BanPick{i, r.streak_champion, .streak, main.games, main.wins, r.streak}
			}
			else {
				BanPick{i, main.champion, .main, main.games, main.wins, 0}
			}
		}
	}
	rank := fn (p BanPick) int {
		return match p.reason {
			.one_trick { 0 }
			.streak { 1 }
			.main { 2 }
		}
	}
	picks.sort_with_compare(fn [rank] (a &BanPick, b &BanPick) int {
		if rank(a) != rank(b) {
			return rank(a) - rank(b)
		}
		if a.streak != b.streak {
			return b.streak - a.streak
		}
		if a.games != b.games {
			return b.games - a.games
		}
		if a.wins != b.wins {
			return b.wins - a.wins
		}
		return a.player - b.player
	})
	mut out := []BanPick{}
	for p in picks {
		if out.len >= max {
			break
		}
		if out.any(it.champion == p.champion) {
			continue
		}
		out << p
	}
	return out
}
