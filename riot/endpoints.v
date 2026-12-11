module riot

import sync

// One method per endpoint Atreus uses (#16). Account and match endpoints go to the regional
// host, the rest to the platform host.

pub fn (mut c Client) account_by_riot_id(p Platform, game_name string, tag_line string) !Account {
	r := p.account_region()
	return get[Account](mut c, r.host(), '${r}', ep_account_by_riot_id, '/riot/account/v1/accounts/by-riot-id/${esc(game_name)}/${esc(tag_line)}')
}

pub fn (mut c Client) account_by_puuid(p Platform, puuid string) !Account {
	r := p.account_region()
	return get[Account](mut c, r.host(), '${r}', ep_account_by_puuid, '/riot/account/v1/accounts/by-puuid/${esc(puuid)}')
}

pub fn (mut c Client) summoner(p Platform, puuid string) !Summoner {
	return get[Summoner](mut c, p.host(), '${p}', ep_summoner, '/lol/summoner/v4/summoners/by-puuid/${esc(puuid)}')
}

// summoner_fresh reads the summoner from Riot, not the cache: the icon the player has now.
pub fn (mut c Client) summoner_fresh(p Platform, puuid string) !Summoner {
	body := c.get_fresh_raw(p.host(), '${p}', ep_summoner, '/lol/summoner/v4/summoners/by-puuid/${esc(puuid)}')!
	return decode[Summoner](body, ep_summoner)
}

// forget_player drops the cached answers about one player that can be named: account,
// summoner, ranks, mastery score and live game. The rest (mastery lists, matches shared with
// nine other players) expire with their TTL (docs/riot.md#endpoints-and-cache-times).
pub fn (mut c Client) forget_player(p Platform, puuid string, game_name string, tag_line string) {
	r := p.account_region()
	id := esc(puuid)
	c.forget('${r}', '/riot/account/v1/accounts/by-puuid/${id}')
	if game_name != '' {
		c.forget('${r}', '/riot/account/v1/accounts/by-riot-id/${esc(game_name)}/${esc(tag_line)}')
	}
	c.forget('${p}', '/lol/summoner/v4/summoners/by-puuid/${id}')
	c.forget('${p}', '/lol/league/v4/entries/by-puuid/${id}')
	c.forget('${p}', '/lol/champion-mastery/v4/scores/by-puuid/${id}')
	c.forget('${p}', '/lol/spectator/v5/active-games/by-summoner/${id}')
}

// league_entries lists the player's ranked queues; empty when unranked.
pub fn (mut c Client) league_entries(p Platform, puuid string) ![]LeagueEntry {
	return get[[]LeagueEntry](mut c, p.host(), '${p}', ep_league, '/lol/league/v4/entries/by-puuid/${esc(puuid)}')
}

// league_page is one page (up to 205 players) of a tier and division of the Solo/Duo ladder,
// for the statistics crawler's seeds.
pub fn (mut c Client) league_page(p Platform, tier string, division string, page int) ![]LeagueEntry {
	return get[[]LeagueEntry](mut c, p.host(), '${p}', ep_league_page, '/lol/league/v4/entries/${queue_solo}/${esc(tier)}/${esc(division)}?page=${page}')
}

// apex_league is the Solo/Duo Master, Grandmaster or Challenger league of the platform.
pub fn (mut c Client) apex_league(p Platform, tier string) !LeagueList {
	ep, path := match tier.to_upper() {
		'CHALLENGER' { ep_league_challenger, 'challengerleagues' }
		'GRANDMASTER' { ep_league_grandmaster, 'grandmasterleagues' }
		else { ep_league_master, 'masterleagues' }
	}
	return get[LeagueList](mut c, p.host(), '${p}', ep, '/lol/league/v4/${path}/by-queue/${queue_solo}')
}

// mastery_all is every champion the player has mastery on, most points first.
pub fn (mut c Client) mastery_all(p Platform, puuid string) ![]Mastery {
	return get[[]Mastery](mut c, p.host(), '${p}', ep_mastery_all, '/lol/champion-mastery/v4/champion-masteries/by-puuid/${esc(puuid)}')
}

pub fn (mut c Client) mastery_top(p Platform, puuid string, count int) ![]Mastery {
	return get[[]Mastery](mut c, p.host(), '${p}', ep_mastery_top, '/lol/champion-mastery/v4/champion-masteries/by-puuid/${esc(puuid)}/top?count=${count}')
}

// mastery_champion is the player's mastery of one champion; not found when never played.
pub fn (mut c Client) mastery_champion(p Platform, puuid string, champion int) !Mastery {
	return get[Mastery](mut c, p.host(), '${p}', ep_mastery_champion, '/lol/champion-mastery/v4/champion-masteries/by-puuid/${esc(puuid)}/by-champion/${champion}')
}

// mastery_score is the sum of the player's champion mastery levels.
pub fn (mut c Client) mastery_score(p Platform, puuid string) !int {
	return get[int](mut c, p.host(), '${p}', ep_mastery_score, '/lol/champion-mastery/v4/scores/by-puuid/${esc(puuid)}')
}

pub fn (mut c Client) match_ids(p Platform, puuid string, q MatchIdsQuery) ![]string {
	r := p.region()
	mut query := 'start=${q.start}&count=${q.count}'
	if queue := q.queue {
		query += '&queue=${queue}'
	}
	if kind := q.kind {
		query += '&type=${esc(kind)}'
	}
	if t := q.start_time {
		query += '&startTime=${t}'
	}
	if t := q.end_time {
		query += '&endTime=${t}'
	}
	return get[[]string](mut c, r.host(), '${r}', ep_match_ids, '/lol/match/v5/matches/by-puuid/${esc(puuid)}/ids?${query}')
}

// cached_match_ids is a player's latest `count` match IDs when another command already asked
// Riot for them (/profile and /lastplayed ask for 20); none otherwise.
pub fn (mut c Client) cached_match_ids(p Platform, puuid string, count int) ?[]string {
	r := p.region()
	return peek[[]string](mut c, '${r}', ep_match_ids, '/lol/match/v5/matches/by-puuid/${esc(puuid)}/ids?start=0&count=${count}')
}

// cached_match is a match already in the cache; none otherwise.
pub fn (mut c Client) cached_match(id string) ?Match {
	r := (platform_of_match(id) or { return none }).region()
	return peek[Match](mut c, '${r}', ep_match, '/lol/match/v5/matches/${esc(id)}')
}

// platform_of_match reads the platform from a match ID such as `LA1_1234567890`.
pub fn platform_of_match(id string) !Platform {
	prefix := id.all_before('_')
	return parse_platform(prefix) or { return error('match id `${id}`: unknown platform') }
}

pub fn (mut c Client) match_by_id(id string) !Match {
	r := platform_of_match(id)!.region()
	return get[Match](mut c, r.host(), '${r}', ep_match, '/lol/match/v5/matches/${esc(id)}')
}

// MatchBatch collects what the threads of matches_by_id read, by position.
@[heap]
struct MatchBatch {
mut:
	mu  &sync.Mutex = sync.new_mutex()
	got map[int]Match
}

// matches_by_id reads several matches, `at_once` at a time (#63): the twenty games of a
// /profile cost the time of four calls instead of twenty. The answer keeps the order of `ids`
// and leaves out the matches that could not be read; `failed` counts them.
pub fn (mut c Client) matches_by_id(ids []string, at_once int) ([]Match, int) {
	n := if at_once < 1 { 1 } else { at_once }
	mut batch := &MatchBatch{}
	mut threads := []thread{}
	for w in 0 .. n {
		threads << spawn c.read_batch(ids, w, n, mut batch)
	}
	threads.wait()
	mut out := []Match{cap: ids.len}
	for i in 0 .. ids.len {
		if m := batch.got[i] {
			out << m
		}
	}
	return out, ids.len - out.len
}

// read_batch reads every `step`-th match from `first`. It is a method because V never frees what
// a closure captures: a closure here would keep every match read.
fn (mut c Client) read_batch(ids []string, first int, step int, mut batch MatchBatch) {
	for i := first; i < ids.len; i += step {
		m := c.match_by_id(ids[i]) or { continue }
		batch.mu.lock()
		batch.got[i] = m
		batch.mu.unlock()
	}
}

pub fn (mut c Client) timeline(id string) !Timeline {
	r := platform_of_match(id)!.region()
	return get[Timeline](mut c, r.host(), '${r}', ep_timeline, '/lol/match/v5/matches/${esc(id)}/timeline')
}

// active_game is the game the player is in now, and false when they are not in one.
pub fn (mut c Client) active_game(p Platform, puuid string) !(CurrentGame, bool) {
	g := get[CurrentGame](mut c, p.host(), '${p}', ep_active_game, '/lol/spectator/v5/active-games/by-summoner/${esc(puuid)}') or {
		if is_not_found(err) {
			return CurrentGame{}, false
		}
		return err
	}
	return g, true
}

pub fn (mut c Client) rotation(p Platform) !Rotation {
	return get[Rotation](mut c, p.host(), '${p}', ep_rotation, '/lol/platform/v3/champion-rotations')
}

pub fn (mut c Client) status(p Platform) !PlatformStatus {
	return get[PlatformStatus](mut c, p.host(), '${p}', ep_status, '/lol/status/v4/platform-data')
}
