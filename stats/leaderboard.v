module stats

// Server leaderboards (#45): the players a server tracks, ranked in one queue by rank, win
// rate or games this week, each with how many places they moved since a week ago.

pub enum Board {
	rank
	winrate
	games
}

// min_board_games is the fewest games for a place on the win rate board: 3 wins of 3 is not
// the best player of the server.
pub const min_board_games = 10

// BoardStanding is a player's ranked record in the queue at one time.
pub struct BoardStanding {
pub:
	tier     string // '' when unranked
	division string
	lp       int
	wins     int
	losses   int
}

pub struct BoardPlayer {
pub:
	puuid string
	name  string
	now   BoardStanding
	then  ?BoardStanding // a week ago; none when nothing was recorded then
}

pub struct BoardRow {
pub:
	player   BoardPlayer
	position int // 1-based; tied players share it, and the next one skips: 1, 2, 2, 4
	score    f64
	// moved is how many places the player rose since a week ago (negative: fell); none when
	// they had no place then, or on the games board, which starts from zero every week.
	moved ?int
}

// board_score places a standing on a board; none leaves the player off it (unranked, too few
// games, no games this week).
pub fn board_score(board Board, now BoardStanding, then ?BoardStanding) ?f64 {
	match board {
		.rank {
			return ladder_value(now.tier, now.division, now.lp)
		}
		.winrate {
			if now.tier == '' {
				return none
			}
			games := now.wins + now.losses
			if games < min_board_games {
				return none
			}
			return f64(now.wins) / f64(games)
		}
		.games {
			before := then or { return none }
			n := (now.wins + now.losses) - (before.wins + before.losses)
			return if n > 0 { f64(n) } else { none }
		}
	}
}

struct Scored {
	i     int
	score f64
	name  string
}

// positions sorts the scored players, best first, ties by name, and numbers them so that tied
// scores share a place.
fn positions(mut scored []Scored) map[int]int {
	scored.sort_with_compare(fn (a &Scored, b &Scored) int {
		if a.score != b.score {
			return if a.score > b.score { -1 } else { 1 }
		}
		return compare_strings(a.name.to_lower(), b.name.to_lower())
	})
	mut out := map[int]int{}
	for k, s in scored {
		out[s.i] = if k > 0 && scored[k - 1].score == s.score {
			out[scored[k - 1].i]
		} else {
			k + 1
		}
	}
	return out
}

// rank_board ranks `players` on `board` and says how many were left off it.
pub fn rank_board(players []BoardPlayer, board Board) ([]BoardRow, int) {
	mut now := []Scored{}
	mut then := []Scored{}
	for i, p in players {
		if s := board_score(board, p.now, p.then) {
			now << Scored{i, s, p.name}
		}
		if board != .games {
			if before := p.then {
				if s := board_score(board, before, none) {
					then << Scored{i, s, p.name}
				}
			}
		}
	}
	place := positions(mut now)
	before := positions(mut then)
	mut rows := []BoardRow{cap: now.len}
	for s in now {
		rows << BoardRow{
			player:   players[s.i]
			position: place[s.i]
			score:    s.score
			moved:    if old := before[s.i] { ?int(old - place[s.i]) } else { none }
		}
	}
	return rows, players.len - rows.len
}
