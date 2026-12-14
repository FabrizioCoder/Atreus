module stats

// /compare (#39): two players' recent games side by side, and the games they played in.

// Totals adds up games for the comparison bars.
pub struct Totals {
pub:
	games   int
	wins    int
	kills   int
	deaths  int
	assists int
	cs      int
	vision  int
	damage  int
	minutes f64
}

pub fn totals(games []Game) Totals {
	mut t := Totals{}
	for g in games {
		t = Totals{
			games:   t.games + 1
			wins:    t.wins + if g.win { 1 } else { 0 }
			kills:   t.kills + g.kills
			deaths:  t.deaths + g.deaths
			assists: t.assists + g.assists
			cs:      t.cs + g.cs
			vision:  t.vision + g.vision
			damage:  t.damage + g.damage
			minutes: t.minutes + g.minutes
		}
	}
	return t
}

pub fn (t Totals) winrate() f64 {
	return if t.games == 0 { 0 } else { f64(t.wins) / f64(t.games) }
}

// kda counts no deaths as one, as the client does.
pub fn (t Totals) kda() f64 {
	return f64(t.kills + t.assists) / f64(if t.deaths == 0 { 1 } else { t.deaths })
}

pub fn (t Totals) per_min(n int) f64 {
	return if t.minutes <= 0 { 0 } else { f64(n) / t.minutes }
}

// Meeting is a game both players were in: on the same team or against each other.
pub struct Meeting {
pub:
	a        Game
	b        Game
	together bool
}

// meetings finds the games in both lists, newest first. Games against bots are left out, and so
// are Arena games in different teams: those finish against everyone, not against each other.
pub fn meetings(a []Game, b []Game) []Meeting {
	mut by := map[string]Game{}
	for g in b {
		by[g.match_id] = g
	}
	mut out := []Meeting{}
	for g in a {
		other := by[g.match_id] or { continue }
		together := same_team(g, other)
		if !g.counts() || (g.is_arena() && !together) {
			continue
		}
		out << Meeting{
			a:        g
			b:        other
			together: together
		}
	}
	out.sort(a.a.ended > b.a.ended)
	return out
}

// HeadToHead is what the meetings add up to: wins of each against the other, and their record
// together.
pub struct HeadToHead {
pub:
	a_wins   int // against each other, games `a` won
	b_wins   int
	together Record
}

pub fn head_to_head(ms []Meeting) HeadToHead {
	mut a_wins, mut b_wins, mut wins, mut losses := 0, 0, 0, 0
	for m in ms {
		if m.together {
			if m.a.win {
				wins++
			} else {
				losses++
			}
		} else if m.a.win {
			a_wins++
		} else {
			b_wins++
		}
	}
	return HeadToHead{
		a_wins:   a_wins
		b_wins:   b_wins
		together: Record{wins, losses}
	}
}

// role_shares is the share of games in each position (TOP … UTILITY), over the games that have
// one; '' collects the rest (Arena, ARAM).
pub fn role_shares(games []Game) map[string]f64 {
	mut out := map[string]f64{}
	if games.len == 0 {
		return out
	}
	for g in games {
		key := if g.position in ['TOP', 'JUNGLE', 'MIDDLE', 'BOTTOM', 'UTILITY'] {
			g.position
		} else {
			''
		}
		out[key] = out[key] + 1.0 / f64(games.len)
	}
	return out
}
