// riot_record records the fixtures of the fake Riot server (#21) from the live API, with every
// piece of player data replaced:
//   RIOT_API_KEY=... v run tools/riot_record <platform> '<game name>#<tag>'
// With --check it writes nothing and fails when a field the fixtures have is gone from the live
// answers: the on-demand contract test (`make riot-contract`).
// It writes riot/fake/fixtures/. Player IDs, names, tags, match and game IDs become fake ones,
// consistently across files, so the fixtures still link up (a match's participants are the
// accounts on disk). Review `git diff` before committing: the tool also refuses to write a
// file that still contains a recorded PUUID or name.
module main

import config
import json2
import net.http
import net.urllib
import os
import regex
import riot
import time

struct Recorder {
	key      string
	platform riot.Platform
mut:
	raw     map[string]string // path -> body, as recorded
	puuids  map[string]string // real -> fake
	names   map[string]string // real game name -> fake
	matches map[string]string // real match id -> fake
	games   map[string]string // real game id -> fake
}

fn (mut r Recorder) fetch(host string, path string) !string {
	mut h := http.new_header()
	h.add_custom('X-Riot-Token', r.key)!
	resp := http.fetch(url: 'https://${host}${path}', header: h)!
	time.sleep(100 * time.millisecond) // stay far below the limits
	if resp.status_code == 404 {
		return error('404')
	}
	if resp.status_code != 200 {
		return error('${path}: HTTP ${resp.status_code}')
	}
	label := host.all_before('.')
	r.raw['${label}${path.all_before('?')}'] = resp.body
	return resp.body
}

fn (mut r Recorder) fake_puuid(real string) string {
	if real == '' {
		return ''
	}
	return r.puuids[real] or {
		fake := 'fake-puuid-${r.puuids.len + 1:03}-' + 'x'.repeat(60)
		r.puuids[real] = fake
		fake
	}
}

fn (mut r Recorder) fake_name(real string) string {
	return r.names[real] or {
		fake := 'Player ${r.names.len + 1}'
		r.names[real] = fake
		fake
	}
}

fn (mut r Recorder) fake_match(real string) string {
	return r.matches[real] or {
		n := 1000000001 + r.matches.len
		fake := '${real.all_before('_')}_${n}'
		r.matches[real] = fake
		r.games[real.all_after('_')] = n.str()
		fake
	}
}

// scrub rewrites one JSON value, key by key.
fn (mut r Recorder) scrub(v json2.Any, key string) json2.Any {
	match v {
		map[string]json2.Any {
			mut out := map[string]json2.Any{}
			for k, x in v {
				if k in ['summonerId', 'accountId', 'summonerName'] {
					continue // older encrypted identifiers: dropped
				}
				out[k] = r.scrub(x, k)
			}
			return out
		}
		[]json2.Any {
			return v.map(r.scrub(it, key))
		}
		string {
			return match key {
				'puuid', 'participants' { json2.Any(r.fake_puuid(v)) }
				'gameName', 'riotIdGameName' { json2.Any(r.fake_name(v)) }
				'tagLine', 'riotIdTagline' { json2.Any('FAKE') }
				'riotId' { json2.Any(r.fake_name(v.all_before('#')) + '#FAKE') }
				'matchId' { json2.Any(r.fake_match(v)) }
				'encryptionKey' { json2.Any('fake-spectator-key') }
				else { json2.Any(r.match_string(v)) }
			}
		}
		i64, int, u64, f64 {
			if key == 'gameId' {
				// Large IDs decode as floats: go through i64 so the lookup key is the digits.
				s := json2.Any(v).i64().str()
				if s !in r.games {
					r.games[s] = (2000000001 + r.games.len).str()
				}
				return json2.Any(r.games[s].i64())
			}
			return v
		}
		else {
			return v
		}
	}
}

// match_string maps a value that is a match ID, as in lists of IDs.
fn (mut r Recorder) match_string(s string) string {
	mut re := regex.regex_opt(r'^[A-Z0-9]+_\d+$') or { return s }
	if re.matches_string(s) {
		return r.fake_match(s)
	}
	return r.puuids[s] or { s }
}

fn main() {
	check := '--check' in os.args
	args := os.args.filter(it != '--check')
	if args.len < 3 {
		eprintln('usage: riot_record [--check] <platform> <game name>#<tag>')
		exit(2)
	}
	config.load_dotenv('.env')
	key := config.secret('RIOT_API_KEY') or {
		eprintln('RIOT_API_KEY is not set')
		exit(2)
	}
	platform := riot.parse_platform(args[1]) or {
		eprintln('unknown platform ${args[1]}')
		exit(2)
	}
	name, tag := args[2].split_once('#') or {
		eprintln('want a Riot ID with a #tag')
		exit(2)
	}
	mut r := Recorder{
		key:      key.reveal()
		platform: platform
	}
	reg := platform.region()
	acc := platform.account_region()
	ph := platform.host()
	account := json2.decode[riot.Account](r.fetch(acc.host(), '/riot/account/v1/accounts/by-riot-id/${urllib.path_escape(name)}/${urllib.path_escape(tag)}')!)!
	p := account.puuid
	r.fetch(acc.host(), '/riot/account/v1/accounts/by-puuid/${p}')!
	r.fetch(ph, '/lol/summoner/v4/summoners/by-puuid/${p}')!
	r.fetch(ph, '/lol/league/v4/entries/by-puuid/${p}')!
	top := json2.decode[[]riot.Mastery](r.fetch(ph, '/lol/champion-mastery/v4/champion-masteries/by-puuid/${p}/top?count=10')!)!
	if top.len > 0 {
		r.fetch(ph, '/lol/champion-mastery/v4/champion-masteries/by-puuid/${p}/by-champion/${top[0].champion_id}')!
	}
	r.fetch(ph, '/lol/champion-mastery/v4/scores/by-puuid/${p}')!
	ids := json2.decode[[]string](r.fetch(reg.host(), '/lol/match/v5/matches/by-puuid/${p}/ids?start=0&count=20')!)!
	for id in ids#[..2] {
		r.fetch(reg.host(), '/lol/match/v5/matches/${id}')!
	}
	if ids.len > 0 {
		r.fetch(reg.host(), '/lol/match/v5/matches/${ids[0]}/timeline')!
	}
	r.fetch(ph, '/lol/spectator/v5/active-games/by-summoner/${p}') or {}
	// A game in progress so /live has a fixture. Featured games answers 403 now; Challenger
	// players are in game often enough.
	chall := json2.decode[json2.Any](r.fetch(ph, '/lol/league/v4/challengerleagues/by-queue/RANKED_SOLO_5x5')!)!
	r.raw.delete('${ph.all_before('.')}/lol/league/v4/challengerleagues/by-queue/RANKED_SOLO_5x5')
	entries := (chall.as_map()['entries'] or { json2.Any([]json2.Any{}) }).as_array()
	for e in entries#[..60] {
		live := (e.as_map()['puuid'] or { json2.Any('') }).str()
		if live != '' && r.fetch(ph, '/lol/spectator/v5/active-games/by-summoner/${live}') or { '' } != '' {
			break
		}
	}
	r.fetch(ph, '/lol/platform/v3/champion-rotations')!
	r.fetch(ph, '/lol/status/v4/platform-data')!

	out := os.join_path('riot', 'fake', 'fixtures')
	if check {
		exit(compare(r.raw, out))
	}
	mut written := 0
	for path, body in r.raw {
		clean := r.scrub(json2.decode[json2.Any](body)!, '')
		text := clean.json_str()
		mut fake_path := path
		for real, fake in r.puuids {
			fake_path = fake_path.replace(real, fake)
		}
		for real, fake in r.matches {
			fake_path = fake_path.replace(real, fake)
		}
		fake_path = fake_path.replace(urllib.path_escape(name), urllib.path_escape(r.fake_name(name))).replace(urllib.path_escape(tag),
			'FAKE')
		for real, _ in r.puuids {
			if text.contains(real) {
				eprintln('refusing ${fake_path}: a recorded PUUID survived')
				exit(1)
			}
		}
		for real, _ in r.names {
			if real.len > 2 && text.contains('"${real}"') {
				eprintln('refusing ${fake_path}: a recorded name survived')
				exit(1)
			}
		}
		file := os.join_path(out, urllib.path_unescape(fake_path) or { fake_path } + '.json')
		os.mkdir_all(os.dir(file))!
		os.write_file(file, text + '\n')!
		written++
	}
	println('wrote ${written} fixtures under ${out}; the recorded account is ${r.fake_name(name)}#FAKE')
}

// endpoint_of names the endpoint of a recorded path ('kr/lol/…'), from riot.endpoints.
fn endpoint_of(path string) string {
	rest := '/' + path.all_after('/')
	for ep in riot.endpoints {
		mut re := regex.regex_opt('^' + ep.template.replace('.', '\\.').split('/').map(if it.starts_with('{') {
			'[^/]+'
		} else {
			it
		}).join('/') + '$') or { continue }
		if re.matches_string(rest) {
			return ep.name
		}
	}
	return ''
}

// shape lists the key paths of a JSON value: `info.participants[].kills`.
fn shape(v json2.Any, prefix string, mut out map[string]bool) {
	match v {
		map[string]json2.Any {
			for k, x in v {
				p := if prefix == '' { k } else { '${prefix}.${k}' }
				out[p] = true
				shape(x, p, mut out)
			}
		}
		[]json2.Any {
			for x in v {
				shape(x, prefix + '[]', mut out)
			}
		}
		else {}
	}
}

// compare checks live answers against the fixtures, endpoint by endpoint. Keys of maps keyed by
// IDs (participantFrames) are left out.
fn compare(live map[string]string, dir string) int {
	mut want := map[string]map[string]bool{}
	for file in os.walk_ext(dir, '.json') {
		ep := endpoint_of(file.all_after(dir + '/').all_before_last('.json'))
		if ep == '' {
			continue
		}
		mut keys := map[string]bool{}
		shape(json2.decode[json2.Any](os.read_file(file) or { continue }) or { continue }, '', mut keys)
		want[ep] = keys
	}
	mut failed := 0
	for path, body in live {
		ep := endpoint_of(path)
		fixture := (want[ep] or { continue }).clone()
		mut got := map[string]bool{}
		shape(json2.decode[json2.Any](body) or { continue }, '', mut got)
		for k, _ in fixture {
			if k.contains('participantFrames.') || k.contains('challenges.') || k.contains('missions.') {
				continue
			}
			if k !in got {
				println('MISSING ${ep}: ${k}')
				failed++
			}
		}
		println('checked ${ep}')
	}
	if failed > 0 {
		println('${failed} fields the fixtures have are gone from the live API')
		return 1
	}
	println('the live API still has every field of the fixtures')
	return 0
}
