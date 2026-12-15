module stats

import time

fn rk(s string) DuoRank {
	p := s.split(' ')
	return DuoRank{
		tier:     p[0]
		division: if p.len > 2 { p[1] } else { 'I' }
		lp:       p.last().int()
	}
}

// Riot's table for Solo/Duo, both ways round.
fn test_can_queue_solo() {
	for pair in ['IRON IV 0|SILVER I 99', 'BRONZE I 0|IRON IV 0', 'SILVER IV 0|GOLD I 0',
		'GOLD IV 0|PLATINUM I 0', 'PLATINUM IV 0|EMERALD I 0', 'EMERALD IV 0|PLATINUM IV 0',
		'EMERALD II 0|DIAMOND III 0', 'DIAMOND IV 0|DIAMOND II 0', 'DIAMOND I 0|DIAMOND I 50',
		'DIAMOND I 0|MASTER 199', 'MASTER 350|MASTER 0'] {
		a, b := rk(pair.all_before('|')), rk(pair.all_after('|'))
		assert can_queue(a, b, false, 'euw1') && can_queue(b, a, false, 'euw1'), pair
	}
	for pair in ['BRONZE I 0|GOLD IV 0', 'SILVER I 0|PLATINUM IV 0', 'GOLD I 0|EMERALD IV 0',
		'PLATINUM I 0|DIAMOND IV 0', 'EMERALD I 0|DIAMOND II 0', 'EMERALD III 0|DIAMOND IV 0',
		'DIAMOND II 0|DIAMOND I 0', 'DIAMOND I 0|MASTER 200', 'DIAMOND II 0|MASTER 0',
		'MASTER 401|MASTER 0', 'GRANDMASTER 500|MASTER 450', 'CHALLENGER 900|CHALLENGER 900'] {
		a, b := rk(pair.all_before('|')), rk(pair.all_after('|'))
		assert !can_queue(a, b, false, 'euw1') && !can_queue(b, a, false, 'euw1'), pair
	}
	// Nobody at Master or above duos in Korea, and an unranked player has no row in the table.
	assert !can_queue(rk('MASTER 50'), rk('DIAMOND I 0'), false, 'kr')
	assert can_queue(rk('DIAMOND I 0'), rk('DIAMOND I 0'), false, 'kr')
	assert !can_queue(DuoRank{}, rk('GOLD I 0'), false, 'euw1')
}

fn test_can_queue_flex() {
	assert can_queue(rk('IRON IV 0'), rk('DIAMOND I 0'), true, 'euw1')
	assert can_queue(DuoRank{}, rk('GOLD I 0'), true, 'euw1')
	assert can_queue(rk('CHALLENGER 900'), rk('EMERALD IV 0'), true, 'kr')
	assert !can_queue(rk('MASTER 0'), rk('PLATINUM I 0'), true, 'euw1')
	assert !can_queue(DuoRank{}, rk('MASTER 0'), true, 'euw1')
}

fn test_role_fit() {
	assert role_fit('BOTTOM', 'UTILITY') == .lane && role_fit('UTILITY', 'BOTTOM') == .lane
	assert role_fit('MIDDLE', 'JUNGLE') == .close && role_fit('JUNGLE', 'TOP') == .close
	assert role_fit('JUNGLE', 'BOTTOM') == .apart && role_fit('TOP', 'MIDDLE') == .apart
	assert role_fit('TOP', 'TOP') == .same
	assert role_fit('', 'TOP') == .unknown
}

const duo_now = time.unix(1_765_800_000)

fn dg(id string, days f64, position string, win bool) Game {
	return Game{
		match_id: id
		queue:    420
		ended:    duo_now.add(-time.Duration(i64(days * 24 * f64(time.hour))))
		position: position
		champion: 10
		team:     100
		win:      win
	}
}

fn dp(name string, rank string, position string, days f64) DuoPlayer {
	return DuoPlayer{
		key:   name
		name:  name
		ranks: if rank == '' { []DuoRank{} } else { [rk(rank)] }
		games: [dg('own-${name}', days, position, true)]
	}
}

fn names(p DuoPicks) []string {
	return p.picks.map(it.name)
}

fn test_duo_picks() {
	me := dp('Ana', 'GOLD II 50', 'BOTTOM', 0)
	gold := rk('GOLD II 50')
	// All else equal, each reason decides on its own: roles, rank, then who played last.
	r := duo_picks(me, gold, [dp('mid', 'GOLD II 50', 'MIDDLE', 1),
		dp('adc', 'GOLD II 50', 'BOTTOM', 1), dp('sup', 'GOLD II 50', 'UTILITY', 1),
		dp('far', 'PLATINUM I 0', 'UTILITY', 1), dp('idle', 'GOLD II 50', 'UTILITY', 20)], false, 'euw1', duo_now)
	assert names(r) == ['sup', 'idle', 'far', 'mid', 'adc'], r.str()
	assert r.role == 'BOTTOM' && r.picks[0].fit == .lane && r.picks[0].champion == 10
	assert (r.picks[2].steps or { -1 }) == 5 && r.apart == 0 && r.away == 0
	// Out of rank, on another region (no account) and away: left out and counted.
	out := duo_picks(me, gold, [dp('emerald', 'EMERALD I 0', 'UTILITY', 1),
		dp('other', '', 'UTILITY', 1), dp('gone', 'GOLD II 0', 'UTILITY', 31), DuoPlayer{
			name:  'new'
			ranks: [gold]
		}], false, 'euw1', duo_now)
	assert out.picks.len == 0 && out.apart == 2 && out.away == 2, out.str()
	// Of two accounts, the one that can queue counts.
	two := duo_picks(me, gold, [
		DuoPlayer{
			...dp('two', '', 'TOP', 1)
			ranks: [rk('DIAMOND I 0'), rk('SILVER I 0'), rk('GOLD IV 0')]
		},
	], false, 'euw1', duo_now)
	assert two.picks[0].rank == rk('GOLD IV 0')
}

// Winning together counts more with more games, and losing together counts against.
fn test_duo_record() {
	gold := rk('GOLD II 50')
	shared := fn (id string, n int, wins int) []Game {
		mut out := []Game{}
		for i in 0 .. n {
			out << dg('${id}${i}', 40 + i, 'TOP', i < wins)
		}
		return out
	}
	mut mine := shared('a', 1, 1)
	mine << shared('b', 12, 9)
	mine << shared('c', 12, 3)
	me := DuoPlayer{
		...dp('Ana', 'GOLD II 50', 'MIDDLE', 0)
		shared: mine
	}
	// On the other team: not together.
	against := shared('b', 12, 9).map(Game{
		...it
		team: 200
		win:  !it.win
	})
	r := duo_picks(me, gold, [
		DuoPlayer{ ...dp('once', 'GOLD II 50', 'TOP', 1), shared: shared('a', 1, 1) },
		DuoPlayer{ ...dp('wins', 'GOLD II 50', 'TOP', 1), shared: shared('b', 12, 9) },
		DuoPlayer{ ...dp('loses', 'GOLD II 50', 'TOP', 1), shared: shared('c', 12, 3) },
		DuoPlayer{ ...dp('rival', 'GOLD II 50', 'TOP', 1), shared: against },
	], false, 'euw1', duo_now)
	assert names(r) == ['wins', 'once', 'rival', 'loses'], r.str()
	assert r.picks[0].together == Record{9, 3} && r.picks[2].together == Record{}
	// ARAM says nothing about a ranked duo.
	aram := shared('a', 1, 1).map(Game{ ...it, position: '', queue: 450 })
	x := duo_picks(DuoPlayer{ ...me, shared: aram }, gold, [
		DuoPlayer{ ...dp('aram', 'GOLD II 50', 'TOP', 1), shared: aram },
	], false, 'euw1', duo_now)
	assert x.picks[0].together == Record{}
}
