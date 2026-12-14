module stats

// Rivalries (#77): what the games that members of a server shared say about them. Everything
// comes from the games tracking stored; nothing is counted in a table of its own, so a match
// stored twice, deleted or out of its retention period never leaves a wrong total behind.

// coop_queues are the games against bots: friends play them together, but nobody is beaten.
pub const coop_queues = [830, 840, 850, 870, 880, 890]

pub const moment_streak = 3 // results in a row worth telling
pub const rivalry_games = 2 // games against each other in a week to be its rivalry
pub const duo_games = 3 // games together in a week to be its duo

// counts says whether a game says anything about two people who were in it.
fn (g Game) counts() bool {
	return g.queue !in coop_queues
}

// Rival is a person in a game, as their server knows them.
pub struct Rival {
pub:
	key  string
	name string
	game Game
}

pub enum MomentKind {
	lane    // a member beat another in the same position
	beat    // members on opposing teams
	won     // together
	carried // together, and the first did much more than the second
	lost    // together
}

// Moment is what a game was for the members in it. The first of each side is who it is about.
pub struct Moment {
pub:
	kind  MomentKind
	left  []Rival // the winners; everyone when they were on one team
	right []Rival // the losers; empty when they were on one team
}

pub fn (m Moment) versus() bool {
	return m.kind in [.lane, .beat]
}

// moment reads a game from the members in it; none when fewer than two of them met.
pub fn moment(players []Rival) ?Moment {
	mut here := players.filter(it.game.counts())
	here.sort_with_compare(fn (a &Rival, b &Rival) int {
		if a.game.damage != b.game.damage {
			return if a.game.damage > b.game.damage { -1 } else { 1 }
		}
		return compare_strings(a.key, b.key)
	})
	if here.any(it.game.is_arena()) {
		here = largest_team(here)
	}
	if here.len < 2 {
		return none
	}
	winners := here.filter(it.game.win)
	losers := here.filter(!it.game.win)
	if winners.len == 0 {
		return Moment{
			kind: .lost
			left: losers
		}
	}
	if losers.len == 0 {
		return Moment{
			kind: if winners.len == 2 && carried(winners[0].game, winners[1].game) {
				.carried
			} else {
				.won
			}
			left: winners
		}
	}
	for w in winners {
		for l in losers {
			if w.game.position != '' && w.game.position == l.game.position {
				return Moment{
					kind:  .lane
					left:  led_by(w, winners)
					right: led_by(l, losers)
				}
			}
		}
	}
	return Moment{
		kind:  .beat
		left:  winners
		right: losers
	}
}

// largest_team keeps the members of one Arena team. Teams of an Arena game do not face each
// other alone, and games stored before the subteam was kept (team 100 or 200) do not say who
// played with whom.
fn largest_team(players []Rival) []Rival {
	mut best := []Rival{}
	for p in players {
		team := players.filter(same_team(it.game, p.game))
		if team.len > best.len {
			best = team.clone()
		}
	}
	return best
}

// led_by puts one of them first.
fn led_by(r Rival, rest []Rival) []Rival {
	mut out := [r]
	out << rest.filter(it.key != r.key)
	return out
}

// same_team: in Arena, only the subteam counts.
fn same_team(a Game, b Game) bool {
	return a.team == b.team && !(a.is_arena() && a.team >= 100)
}

// carried: twice the damage or more, a better KDA, and a hard game for the other. Supports
// carry and are carried in ways damage does not show, so a game with one says nothing.
fn carried(a Game, b Game) bool {
	if a.position in ['', 'UTILITY'] || b.position in ['', 'UTILITY'] {
		return false
	}
	ka, kb := totals([a]).kda(), totals([b]).kda()
	return a.damage >= 2 * b.damage && ka > kb && kb < 2
}

// squad are the results of the games all of them played on one team, newest first.
pub fn squad(people [][]Game) []Game {
	if people.len == 0 {
		return []
	}
	mut out := people[0].filter(it.counts())
	for other in people[1..] {
		mut by := map[string]Game{}
		for g in other {
			by[g.match_id] = g
		}
		out = out.filter(same_team(it, by[it.match_id] or { Game{ team: -1 } }))
	}
	out.sort(a.ended > b.ended)
	return out
}

// Pairing is a server's pair of the week: the two who met most against each other or, when
// nobody did, the two who played most together.
pub struct Pairing {
pub:
	a       RivalGames
	b       RivalGames
	versus  bool
	against Record // games `a` won and lost against `b`
	as_duo  Record
}

pub struct RivalGames {
pub:
	key   string
	name  string
	games []Game
}

fn (p Pairing) games() int {
	r := if p.versus { p.against } else { p.as_duo }
	return r.wins + r.losses
}

// gap is how far from even a rivalry is: the closer one is the hotter.
fn (p Pairing) gap() int {
	d := p.against.wins - p.against.losses
	return if d < 0 { -d } else { d }
}

// pair_of_the_week picks it from the games of one period. The winner of a rivalry goes first.
pub fn pair_of_the_week(people []RivalGames) ?Pairing {
	mut best := ?Pairing(none)
	for i, x in people {
		for y in people[i + 1..] {
			h := head_to_head(meetings(x.games, y.games))
			mut p := Pairing{
				a:       x
				b:       y
				versus:  h.a_wins + h.b_wins >= rivalry_games
				against: Record{h.a_wins, h.b_wins}
				as_duo:  h.together
			}
			if p.versus && h.b_wins > h.a_wins {
				p = Pairing{
					...p
					a:       y
					b:       x
					against: Record{h.b_wins, h.a_wins}
				}
			}
			if !p.versus && p.games() < duo_games {
				continue
			}
			if hotter(p, best) {
				best = p
			}
		}
	}
	return best
}

fn hotter(p Pairing, best ?Pairing) bool {
	b := best or { return true }
	if p.versus != b.versus {
		return p.versus
	}
	if p.games() != b.games() {
		return p.games() > b.games()
	}
	if p.versus && p.gap() != b.gap() {
		return p.gap() < b.gap()
	}
	if !p.versus && p.as_duo.wins != b.as_duo.wins {
		return p.as_duo.wins > b.as_duo.wins
	}
	return '${p.a.name}/${p.b.name}'.to_lower() < '${b.a.name}/${b.b.name}'.to_lower()
}
