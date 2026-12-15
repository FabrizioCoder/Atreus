module commands

import i18n
import json2
import obs
import os
import render
import riot
import riot.fake
import staticdata
import stats
import store
import time
import veyfert
import veyfert.discord
import veyfert.testing

// The /profile, /rank, /history and /match tests run against the fake Riot server. V compiles
// each _test.v file alone, so this file has its own setup.
const lk_fixtures = os.join_path(os.dir(os.dir(@FILE)), 'riot', 'fake', 'fixtures')

struct LookupSetup {
mut:
	app    &App
	server &fake.Server
	bot    &veyfert.Client
	api    &testing.Transport
	name   string // the recorded Riot ID, on kr
	tag    string
	puuid  string
}

fn lk_setup() LookupSetup {
	mut server := fake.start(lk_fixtures) or { panic(err) }
	kv := store.new_memory_kv()
	rc := riot.new_client(riot.HttpTransport{}, riot.new_memory_limiter([
		riot.Limit{100, time.second},
	]), kv, riot.ClientOptions{
		key:      fn () string {
			return 'RGAPI-test' // gitleaks:allow (fake)
		}
		base_url: server.base_url()
	})
	app := &App{
		version:    'test'
		website:    ''
		log:        obs.memory_logger()
		metrics:    obs.new_metrics()
		kv:         kv
		riot:       rc
		renderer:   render.new_renderer() or { panic(err) }
		lane_check: true
	}
	mut api := testing.new_transport()
	mut bot := testing.client(none, api)
	install_defaults(mut bot, app)
	add_all(mut bot, app)
	dir := os.join_path(lk_fixtures, 'asia', 'riot', 'account', 'v1', 'accounts', 'by-riot-id')
	name := os.ls(dir) or { panic(err) }[0]
	tag := (os.ls(os.join_path(dir, name)) or { panic(err) })[0].all_before('.json')
	acc := json2.decode[riot.Account](os.read_file(os.join_path(dir, name, tag + '.json')) or {
		panic(err)
	}) or { panic(err) }
	return LookupSetup{
		app:    app
		server: server
		bot:    bot
		api:    api
		name:   name
		tag:    tag
		puuid:  acc.puuid
	}
}

fn (mut s LookupSetup) close() {
	s.server.close()
}

// pt_run sends /profile with `options` and returns the deferral and the edit that answers it.
fn (mut s LookupSetup) pt_run(options string, user string) (string, string) {
	before := s.api.requests().len
	first := s.bot.handle_http(testing.command_interaction('profile', options, user_id: user),
		2 * time.second).body
	edit := s.api.wait(before + 1, 15 * time.second) or { panic('no edit') }
	return first, edit.body
}

fn (s LookupSetup) pt_by_id() string {
	return '[{"name":"riot_id","type":3,"value":"${s.name}#${s.tag}"},{"name":"region","type":3,"value":"kr"}]'
}

// A Riot ID gets the summary card with page controls; the matches Riot lost are skipped.
fn test_profile_by_riot_id() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	first, card := s.pt_run(s.pt_by_id(), '7')
	assert first.contains('"type":5'), 'deferred'
	assert !first.contains('"flags":64'), 'public'
	assert card.contains('attachment://card.png'), card
	assert card.contains('${s.name}#${s.tag}') && card.contains('KR'), card
	assert card.contains('Diamond I 75 LP'), 'the text fallback has the rank: ${card}'
	assert card.contains('pg:profile:'), 'page controls'
	assert card.contains('Ranked') && card.contains('Champions')
}

// in_dm is the same interaction sent from a DM: no server, and `user` instead of `member`.
fn in_dm(payload string) string {
	user := payload.find_between('"member":{"user":', ',"roles"')
	member := '"member":{' + payload.find_between('"member":{', '},"app_permissions"') + '}'
	return payload.replace('"guild_id":"30",', '').replace(member, '"user":${user},"context":1')
}

// A DM has no server and no member (#74): the command answers, and the same person can turn its
// pages there.
fn test_profile_in_a_dm() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	dm := in_dm(testing.command_interaction('profile', s.pt_by_id()))
	assert !dm.contains('guild_id') && !dm.contains('"member"'), dm
	assert dm.contains('"user":{"id":"7"'), dm
	first := s.bot.handle_http(dm, 2 * time.second).body
	assert first.contains('"type":5') && !first.contains('"flags":64'), first
	card := s.api.wait(1, 15 * time.second) or { return error('no card') }.body
	assert card.contains('attachment://card.png'), card
	button := 'pg:profile:' + card.all_after('pg:profile:').all_before('"')
	mine := s.bot.handle_http(in_dm(testing.component_interaction(button, [])), 2 * time.second).body
	assert mine.contains('"type":6'), mine
	other := s.bot.handle_http(in_dm(testing.component_interaction(button, [], user_id: '8')),
		2 * time.second).body
	assert other.contains('"type":4') && other.contains('"flags":64'), other
}

// Every page renders from the stored arguments.
fn test_profile_pages_render() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	tr := i18n.new(i18n.english)
	args := json2.encode(ProfileArgs{
		platform:  'kr'
		game_name: s.name
		tag_line:  s.tag
		puuid:     s.puuid
	})
	f := s.app.pagers['profile'] or { return error('profile is not paged') }
	for page in 0 .. 3 {
		p := f(args, page, false, tr)!
		assert p.image.width == 1200 && p.image.height == 675
		assert p.labels == ['Summary', 'Ranked', 'Champions']
		assert p.alt.contains(p.labels[page])
	}
	// Refresh drops the cached answers and renders again.
	assert f(args, 0, true, tr)!.labels.len == 3
}

fn test_profile_unknown_riot_id_is_text() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	_, edit := s.pt_run('[{"name":"riot_id","type":3,"value":"Nobody#NONE"},{"name":"region","type":3,"value":"kr"}]',
		'7')
	// The Riot ID is escaped for Markdown: Nobody\#NONE.
	assert edit.contains('No player **Nobody') && edit.contains('NONE** on KR'), edit
	assert !edit.contains('attachment://'), 'no image for an unknown player'
}

fn test_profile_without_an_account() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	// The target is resolved before deferring, so the answer is immediate and private.
	first := s.bot.handle_http(testing.command_interaction('profile', '[]', user_id: '7'),
		2 * time.second).body
	assert first.contains('You have no linked account'), first
	assert first.contains('"flags":64'), first
}

// The linked account of the caller, or of someone else.
fn test_profile_targets() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	mut accounts := s.app.accounts
	accounts.link(store.LinkedAccount{
		discord_id: 9
		puuid:      s.puuid
		platform:   'kr'
		game_name:  s.name
		tag_line:   s.tag
	})!
	info := InteractionInfo{
		user_id: '7'
	}
	other := discord.User{
		id:       discord.Snowflake{9}
		username: 'nine'
	}
	t := s.app.profile_target(none, none, other, info)!
	assert t.puuid == s.puuid && t.platform == .kr
	nobody := discord.User{
		id:       discord.Snowflake{8}
		username: 'eight_*'
	}
	s.app.profile_target(none, none, nobody, info) or {
		assert s.app.error_text(i18n.new(i18n.english), err, '').contains('eight\\_\\* has no linked Riot account')
		mine := s.app.profile_target(none, none, none, InteractionInfo{ user_id: '9' })!
		assert mine.puuid == s.puuid
		return
	}
	assert false, 'a user without accounts is an error'
}

// An unranked player: both panels say so and the graph explains when history starts.
fn test_profile_unranked() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	s.server.fail(fake.Fault{
		prefix: '/kr/lol/league'
		status: 200
		times:  -1
		body:   '[]'
	})
	tr := i18n.new(i18n.spanish)
	d := s.app.profile_data(ProfileArgs{
		platform:  'kr'
		game_name: s.name
		tag_line:  s.tag
		puuid:     s.puuid
	}, false)!
	assert d.solo == none && d.flex == none
	look := StaticLook{}
	ranked := s.app.profile_ranked(d, render.ProfileTabs{}, look, tr)
	assert ranked.solo.unranked && ranked.solo.tier == 'Sin clasificar'
	assert ranked.graph.values.len == 0 && ranked.graph.empty.contains('/seguir')
	summary := s.app.profile_summary(d, render.ProfileTabs{}, look, tr)
	assert summary.rank.unranked
	assert summary.form.len <= profile_form
	assert profile_summary_line(d, tr).contains('Sin clasificar')
}

fn test_lp_graph() {
	tr := i18n.new(i18n.spanish)
	t0 := time.unix(1_700_000_000)
	snap := fn [t0] (h int, tier string, div string, lp int) store.LpSnapshot {
		return store.LpSnapshot{
			taken_at: t0.add(h * time.hour)
			tier:     tier
			division: div
			lp:       lp
		}
	}
	history := [snap(0, 'EMERALD', 'III', 20), snap(1, 'EMERALD', 'II', 40),
		snap(2, 'EMERALD', 'I', 34), snap(3, 'EMERALD', 'II', 90)]
	now := riot.LeagueEntry{
		tier:          'EMERALD'
		rank:          'II'
		league_points: 67
	}
	g := lp_graph(history, now, true, tr)
	assert g.values == [2120.0, 2240, 2334, 2290, 2267]
	assert g.guides.map(it.label) == ['E3', 'E2', 'E1']
	assert g.peak == 'Pico: Esmeralda I · 34 LP'
	// The standing now is not repeated when the last snapshot already says it.
	assert lp_graph(history, riot.LeagueEntry{
		tier:          'EMERALD'
		rank:          'II'
		league_points: 90
	}, true, tr).values.len == 4
	// Too short to draw: whether a server must follow the account, or it only needs more games.
	assert lp_graph([], now, false, tr).empty.contains('/seguir')
	assert lp_graph([], now, true, tr).empty.contains('cada partida clasificatoria')
	assert lp_graph([snap(0, 'MASTER', 'I', 10)], riot.LeagueEntry{
		tier:          'GRANDMASTER'
		rank:          'I'
		league_points: 420
	}, true, tr).peak == 'Pico: Gran Maestro · 420 LP'
}

fn test_profile_formats() {
	en := i18n.new(i18n.english)
	es := i18n.new(i18n.spanish)
	assert compact(950, en) == '950'
	assert compact(412_345, en) == '412k'
	assert compact(1_234_567, en) == '1.2M'
	assert compact(1_234_567, es) == '1,2M'
	assert ago(30 * time.second, en) == '1 min'
	assert ago(2 * time.hour + 5 * time.minute, en) == '2 h'
	assert ago(50 * time.hour, es) == '2 d'
	assert rank_name('EMERALD', 'II', es) == 'Esmeralda II'
	assert rank_name('CHALLENGER', 'I', en) == 'Challenger'
}

// /rank: every queue by default, one with the filter; Arena is unranked in league-v4.
fn test_rank_all_and_one_queue() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	before := s.api.requests().len
	s.bot.handle_http(testing.command_interaction('rank', s.pt_by_id(), user_id: '7'),
		2 * time.second)
	all := s.api.wait(before + 1, 15 * time.second) or { panic('no edit') }.body
	assert all.contains('Solo/Duo Diamond I 75 LP') && all.contains('Flex Unranked')
		&& all.contains('Arena Unranked'), all
	assert all.contains('attachment://card.png') && all.contains('pg:rank:'), all
	tr := i18n.new(i18n.spanish)
	f := s.app.pagers['rank'] or { return error('rank is not paged') }
	one := f(json2.encode(RankArgs{
		platform:  'kr'
		game_name: s.name
		tag_line:  s.tag
		puuid:     s.puuid
		queue:     'flex'
	}), 0, false, tr)!
	assert one.summary.contains('Flexible Sin clasificar') && !one.summary.contains('Solo/Dúo'), one.summary
	assert one.image.height == 480
	assert one.labels == ['Rango']
}

fn test_history() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	before := s.api.requests().len
	s.bot.handle_http(testing.command_interaction('history', s.pt_by_id(), user_id: '7'),
		2 * time.second)
	edit := s.api.wait(before + 1, 20 * time.second) or { panic('no edit') }.body
	assert edit.contains('attachment://card.png') && edit.contains('pg:history:'), edit
	assert edit.contains('on this page'), edit
	// No matches: a text answer, not an empty card.
	s.server.fail(fake.Fault{
		prefix: '/asia/lol/match/v5/matches/by-puuid'
		status: 200
		times:  -1
		body:   '[]'
	})
	f := s.app.pagers['history'] or { return error('history is not paged') }
	args := json2.encode(RankArgs{
		platform:  'kr'
		game_name: s.name
		tag_line:  s.tag
		puuid:     s.puuid
		queue:     'arena'
	})
	f(args, 0, true, i18n.new(i18n.english)) or {
		assert s.app.error_text(i18n.new(i18n.english), err, '').contains('has no recent matches')
		return
	}
	assert false, 'no matches is an error'
}

fn test_history_rows() {
	en := i18n.new(i18n.english)
	es := i18n.new(i18n.spanish)
	assert place(1, en) == '1st place' && place(3, en) == '3rd place' && place(12, en) == '12th place'
	assert place(3, es) == '3.º lugar'
	assert queue_name(420, es) == 'Solo/Dúo' && queue_name(99999, en) == 'Other'
	assert history_ago(30 * time.hour, es) == 'ayer'
	assert signed(5) == '+5' && signed(-3) == '-3' && signed(0) == '0'
	game := stats.Game{
		match_id: 'm'
		queue:    420
		ended:    time.now().add(-2 * time.hour)
		minutes:  25
		seconds:  25 * 60 + 7
		kills:    8
		deaths:   2
		assists:  11
		cs:       200
		win:      true
		items:    [3089, 0, 0, 0, 0, 0]
	}
	row := history_row(game, {
		'm': 21
	}, StaticLook{}, en)
	assert row.title == 'Victory' && row.sub == 'Solo/Duo · 25:07'
	assert row.main == '8 / 2 / 11' && row.main_sub == '9.5 KDA'
	assert row.detail == '200 CS · 8.0' && row.lp == '+21' && row.lp_up
	assert row.items.len == 6 && row.ago == '2 h'
	arena := history_row(stats.Game{
		...game
		queue:     1700
		placement: 3
	}, map[string]int{}, StaticLook{}, es)
	assert arena.result == .arena && arena.main == '3.º lugar' && arena.lp == ''
	assert arena.main_sub == '8 / 2 / 11' && arena.sub == '25:07' && arena.detail == ''
	trio := history_row(stats.Game{
		...game
		queue:     1750
		placement: 4
		mates:     [92, 432]
	}, map[string]int{}, StaticLook{}, es)
	assert trio.title == 'Arena' && trio.main == '4.º lugar'
	assert trio.detail == 'con' && trio.mates.len == 2
	assert game_result(stats.Game{ queue: 1750, placement: 1 }, en) == '1st place'
	assert game_result(game, en) == 'Victory'
}

// Riot filters match IDs by one queue, and Arena has several.
fn test_history_of_arena_reads_every_arena_queue() ! {
	assert newest_ids([['LA2_30', 'LA2_9'], [], ['LA2_100', 'LA2_30']], 10) == [
		'LA2_100',
		'LA2_30',
		'LA2_9',
	]
	assert newest_ids([['LA2_3', 'LA2_2'], ['LA2_4']], 2) == ['LA2_4', 'LA2_3']
	places := [stats.Game{
		placement: 1
	}, stats.Game{
		placement: 4
	}]
	assert average_place(places) == 2.5 && average_place([]stats.Game{}) == 0
	mut s := lk_setup()
	defer {
		s.close()
	}
	mut rc := s.app.riot_client()!
	p := region_of('kr') or { return error('no region') }
	before := s.server.calls('/asia/lol/match/v5/matches/by-puuid')
	history_ids(mut rc, p, s.puuid, HistoryQueue.arena, 21)!
	assert s.server.calls('/asia/lol/match/v5/matches/by-puuid') - before == stats.arena_queues.len
}

fn (s LookupSetup) mt_args(match_id string) string {
	return json2.encode(MatchArgs{
		platform:  'kr'
		game_name: s.name
		tag_line:  s.tag
		puuid:     s.puuid
		match_id:  match_id
		number:    1
	})
}

// /match answers with the summary card and page controls for the three pages.
fn test_match_command() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	before := s.api.requests().len
	options := '[{"name":"riot_id","type":3,"value":"${s.name}#${s.tag}"},{"name":"region","type":3,"value":"kr"},{"name":"number","type":4,"value":2}]'
	first := s.bot.handle_http(testing.command_interaction('match', options, user_id: '7'),
		2 * time.second).body
	assert first.contains('"type":5'), 'deferred'
	edit := s.api.wait(before + 1, 20 * time.second) or { panic('no edit') }.body
	assert edit.contains('attachment://card.png') && edit.contains('pg:match:'), edit
	assert edit.contains('LeBlanc') || edit.contains('Leblanc'), 'match 2 is the LeBlanc game: ${edit}'
	assert edit.contains('Scoreboard') && edit.contains('Timeline'), edit
}

// Every page renders from the stored arguments; a match Riot lost is a text answer.
fn test_match_pages() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	tr := i18n.new(i18n.english)
	f := s.app.pagers['match'] or { return error('match is not paged') }
	args := s.mt_args('KR_1000000001')
	for page in 0 .. 3 {
		p := f(args, page, false, tr)!
		assert p.image.width == 1200 && p.image.height == 675
		assert p.labels == ['Summary', 'Scoreboard', 'Timeline']
		assert p.alt.contains(p.labels[page])
		assert p.summary.contains('Galio') && p.summary.contains('Victory'), p.summary
	}
	f(s.mt_args('KR_1000000009'), 0, false, tr) or {
		assert s.app.error_text(tr, err, '').contains('no longer has that match')
		return
	}
	assert false, 'a lost match is an error'
}

fn mt_match(s LookupSetup) !riot.Match {
	mut rc := s.app.riot_client()!
	return rc.match_by_id('KR_1000000001')!
}

// The page models carry the facts of KR_1000000001, where the player is Galio on red.
fn test_match_models() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	tr := i18n.new(i18n.english)
	m := mt_match(s)!
	me := stats.participant(m, s.puuid) or { return error('not in the match') }
	tabs := render.MatchTabs{
		labels: match_labels(m, tr)
	}
	sum := s.app.match_summary(m, me, tabs, StaticLook{}, tr)
	assert sum.champion == 'Galio' && sum.result == 'Victory' && sum.outcome == .win
	assert sum.role.starts_with('Mid')
	assert sum.stats.len == 4 && sum.items.len == 6 && sum.spells.len == 2
	assert sum.score.contains('/100')
	board := s.app.match_scoreboard(m, me, tabs, StaticLook{}, tr)
	assert board.teams.len == 2
	assert board.teams[0].win && board.teams[0].title == 'Victory · red team', 'the winner first'
	assert board.teams[0].rows.len == 5 && board.teams[1].rows.len == 5
	assert board.teams[0].rows.filter(it.me).len == 1
	assert board.teams.all(it.rows.all(it.damage >= 0 && it.damage <= 1))
	assert board.teams.any(it.rows.any(it.damage == 1)), 'the top damage is the scale'
	mut rc := s.app.riot_client()!
	tl := rc.timeline(m.metadata.match_id)!
	line := match_timeline(m, tl, me, tabs, StaticLook{}, tr)
	assert line.lead.len > 1 && line.max_label.starts_with('Max ')
	assert line.marks.len > 0 && line.marks[0].letter == '1st'
	assert line.tiles.len == 4
	assert line.tiles[0].value == '2:42' && line.tiles[0].side.starts_with('Blue · ')
	assert line.tiles[1].value == '${stats.objectives(tl, m).filter(it.kind == .dragon && it.team == stats.blue).len} – ${stats.objectives(tl, m).filter(it.kind == .dragon && it.team == stats.red).len}'
	assert line.tiles[1].side == '', 'Chemtech with team 0 is the rift, not a soul'
	assert line.tiles[3].you && line.tiles[3].value.ends_with('KP')
}

// A remake is only the summary; Arena has the augments instead of the timeline.
fn test_match_labels() {
	tr := i18n.new(i18n.spanish)
	ranked := riot.Match{
		info: riot.MatchInfo{
			queue_id: 420
		}
	}
	assert match_labels(ranked, tr) == ['Resumen', 'Marcador', 'Línea de tiempo']
	for queue in stats.arena_queues {
		arena := riot.Match{
			info: riot.MatchInfo{
				queue_id: queue
			}
		}
		assert match_labels(arena, tr) == ['Resumen', 'Marcador', 'Aumentos']
		assert match_queue(arena, tr) == 'Arena'
		assert queue_name(queue, tr) == 'Arena'
	}
	newer := riot.Match{
		info: riot.MatchInfo{
			game_mode: 'CHERRY'
			queue_id:  1799
		}
	}
	assert match_labels(newer, tr).len == 3 && match_queue(newer, tr) == 'Arena'
	remake := riot.Match{
		info: riot.MatchInfo{
			queue_id:           420
			end_of_game_result: 'Abort_Unexpected'
		}
	}
	assert match_labels(remake, tr) == ['Resumen']
}

// An Arena game of six teams of three: the scoreboard has a block per team, by placement.
fn test_match_arena() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	es := i18n.new(i18n.spanish)
	mut players := []riot.Participant{}
	for i in 0 .. 18 {
		team := i % 6 + 1
		players << riot.Participant{
			participant_id:                  i + 1
			puuid:                           'p${i}'
			riot_id_game_name:               'Jugador ${i}'
			champion_name:                   'C${i}'
			team_id:                         if team > 3 { 100 } else { 200 }
			win:                             team > 3
			player_subteam_id:               team
			placement:                       7 - team
			kills:                           i
			gold_earned:                     10000
			total_damage_dealt_to_champions: 1000 * (i + 1)
			total_damage_taken:              5000
			player_augment1:                 1344
			player_augment2:                 if i == 8 { 999999 } else { 390 }
		}
	}
	m := riot.Match{
		info: riot.MatchInfo{
			game_mode:     'CHERRY'
			queue_id:      1750
			game_duration: 1541
			participants:  players
		}
	}
	me := players[8] // subteam 3, so fourth
	tabs := render.MatchTabs{
		labels: match_labels(m, es)
	}
	look := StaticLook{
		store:    staticdata.new_store('/nowhere')
		augments: &staticdata.Augments{
			by_id: {
				1344: staticdata.Augment{
					id:    1344
					name:  'Forma Final'
					grade: 'kPrismatic'
				}
			}
		}
	}
	sum := s.app.match_summary(m, me, tabs, look, es)
	assert sum.augments.map(it.name) == ['Forma Final'], 'without the one the list does not have'
	assert s.app.match_summary(m, me, tabs, StaticLook{}, es).augments.len == 0
	assert sum.result == '4.º lugar' && sum.outcome == .arena
	assert sum.role == 'Con C2 + C14', sum.role
	assert sum.stats.map(it.label) == ['Oro', 'Daño', 'KP', 'Recibido']
	assert sum.stats[2].sub == '8 / 24', 'the kills of the team of three'
	board := s.app.match_scoreboard(m, me, tabs, StaticLook{}, es)
	assert board.grid && board.teams.len == 6
	assert board.teams.all(it.rows.len == 3)
	assert board.teams.map(it.title) == ['1.º lugar', '2.º lugar', '3.º lugar', '4.º lugar',
		'5.º lugar', '6.º lugar']
	assert board.teams.map(it.win) == [true, true, true, false, false, false]
	assert board.teams[3].rows.map(it.name) == ['Jugador 2', 'Jugador 8', 'Jugador 14']
	assert board.teams[3].rows.map(it.me) == [false, true, false]
	assert board.teams[3].totals == '30,0K oro', board.teams[3].totals
	assert board.render(s.app.card_renderer()!)!.height == 675
	picked := s.app.match_augments(m, me, tabs, look, es)
	assert picked.grid && picked.augments && picked.teams.len == 6
	assert picked.teams.all(it.rows.all(it.augments.len == 2))
	assert picked.teams[3].rows[1].augments[0].grade == .prismatic
	assert picked.render(s.app.card_renderer()!)!.height == 675
}

fn test_match_formats() {
	en := i18n.new(i18n.english)
	assert clock(162383) == '2:42' && clock(0) == '0:00'
	assert signed_k(6800, en) == '+6.8k' && signed_k(-450, en) == '-450' && signed_k(0, en) == '0'
}

// /rotation: Riot's free champions, the card rendered once per rotation.
fn test_rotation() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	en := i18n.new(i18n.english)
	f := s.app.pagers['rotation'] or { return error('rotation is not paged') }
	args := json2.encode(RotationArgs{
		platform: 'kr'
	})
	p := f(args, 0, false, en)!
	assert p.image.width == 1200 && p.image.height == 675
	assert p.summary.starts_with('**20 free champions**'), p.summary
	assert f(args, 0, false, en)!.image.png == p.image.png, 'the cached card'
}

fn test_next_tuesday() {
	wednesday := time.new(year: 2026, month: 12, day: 9, hour: 12)
	assert next_tuesday(wednesday).day == 15
	assert next_tuesday(wednesday.add_days(6)).day == 22, 'on a Tuesday, the next one'
	assert next_tuesday(wednesday.add_days(5)).day == 15, 'Monday'
}

fn (s LookupSetup) player_args() string {
	return json2.encode(ProfileArgs{
		platform:  'kr'
		game_name: s.name
		tag_line:  s.tag
		puuid:     s.puuid
	})
}

// /mastery draws the top champions from champion-mastery-v4, most points first.
fn test_mastery_page() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	en := i18n.new(i18n.english)
	f := s.app.pagers['mastery'] or { return error('mastery is not paged') }
	p := f(s.player_args(), 0, false, en)!
	assert p.image.width == 1200 && p.image.height == 675
	// The Riot ID is escaped for Markdown: `#` reads `\#`.
	assert p.summary.starts_with('**${s.name}\\#${s.tag}**: '), p.summary
	assert p.summary.contains('mastery 60 with 633,199 points'), p.summary
	assert p.labels == ['Mastery']
}

// /lastplayed: the time from mastery, the game from recent matches, and "never" on a 404.
fn test_lastplayed_page() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	es := i18n.new(i18n.latam_spanish)
	f := s.app.pagers['lastplayed'] or { return error('lastplayed is not paged') }
	played := f('{"player":${s.player_args()},"champion":7}', 0, false, es)!
	assert played.image.width == 1200 && played.image.height == 480
	assert played.summary.contains('<t:') && played.summary.contains(':R>'), played.summary
	// The card has the date; only the message has a relative time.
	assert played.alt.contains(' el ') && played.alt.contains(' 20'), played.alt
	assert !played.alt.contains('hace'), played.alt
	never := f('{"player":${s.player_args()},"champion":103}', 0, false, es)!
	assert never.image.height == 480
	assert never.summary.contains('nunca'), never.summary
	assert !never.summary.contains('<t:'), never.summary
}

fn test_long_ago_and_progress() {
	en := i18n.new(i18n.english)
	assert long_ago(3 * 24 * time.hour, en) == '3 days ago'
	assert long_ago(65 * 24 * time.hour, en) == '2 months ago'
	assert long_ago(800 * 24 * time.hour, en) == '2 years ago'
	assert mastery_progress(riot.Mastery{
		points_since_last_level: 30
		points_until_next_level: 70
	}) == 0.3
	assert mastery_progress(riot.Mastery{}) == 1.0
}

fn live_args(n int, name string) string {
	puuid := 'fake-puuid-${n:03}-'
	return json2.encode(ProfileArgs{
		platform:  'kr'
		game_name: name
		tag_line:  'FAKE'
		puuid:     puuid + 'x'.repeat(75 - puuid.len)
	})
}

// /live on a player who is not playing is a text answer, not a card.
fn test_live_not_in_game() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	en := i18n.new(i18n.english)
	f := s.app.pagers['live'] or { return error('live is not paged') }
	f(s.player_args(), 0, false, en) or {
		assert s.app.error_text(en, err, '').contains('is not in a game'), err.msg()
		return
	}
	assert false, 'not in a game is an error'
}

// A ranked game: both pages, and the ranks cost one league call per player, once.
fn test_live_ranked_game() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	en := i18n.new(i18n.english)
	f := s.app.pagers['live'] or { return error('live is not paged') }
	args := live_args(32, 'Sombra Arcana')
	teams := f(args, 0, false, en)!
	assert teams.image.width == 1200 && teams.image.height == 780
	assert teams.labels == ['Teams', 'Runes and bans']
	assert teams.summary.contains('Solo/Duo'), teams.summary
	assert s.server.calls('/kr/lol/league') == 10, 'one call per player'
	runes := f(args, 1, false, en)!
	assert runes.image.height == 780 && runes.image.png != teams.image.png
	assert s.server.calls('/kr/lol/league') == 10, 'the second page reads the cache'
}

// ARAM has no ranks: no league calls at all.
fn test_live_aram_game() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	es := i18n.new(i18n.latam_spanish)
	f := s.app.pagers['live'] or { return error('live is not paged') }
	p := f(live_args(22, 'Player 24'), 0, false, es)!
	assert p.image.height == 780
	assert p.summary.contains('ARAM') && p.summary.contains('<t:'), p.summary
	assert s.server.calls('/kr/lol/league') == 0
}

// Riot lists the 18 players of Arena as one team and does not say who plays with whom.
fn test_live_arena_game() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	mut players := []string{}
	for i in 0 .. 18 {
		players << '{"puuid":"arena-${i}","riotId":"Jugador ${i}#FAKE","championId":${i + 1},"teamId":100,"spell1Id":2201,"spell2Id":2202,"bot":false}'
	}
	s.server.fail(fake.Fault{
		prefix: '/kr/lol/spectator'
		status: 200
		times:  -1
		body:   '{"gameId":5,"gameMode":"CHERRY","gameType":"MATCHED","gameQueueConfigId":1750,"mapId":30,"gameLength":60,"participants":[${players.join(',')}],"bannedChampions":[]}'
	})
	f := s.app.pagers['live'] or { return error('live is not paged') }
	args := json2.encode(ProfileArgs{
		platform:  'kr'
		game_name: 'Jugador 4'
		tag_line:  'FAKE'
		puuid:     'arena-4'
	})
	p := f(args, 0, false, i18n.new(i18n.spanish))!
	assert p.labels == ['Jugadores'] && p.image.height == 780
	assert p.summary.contains('Arena'), p.summary
	assert !p.alt.contains('contra'), p.alt
	assert s.server.calls('/kr/lol/league') == 0
}

fn live_line(champion int, wins []bool, on []bool) LiveLine {
	mut games := []stats.Game{}
	for w in wins {
		games << stats.Game{
			champion: champion
			win:      w
		}
	}
	for w in on {
		games << stats.Game{
			champion: champion + 1
			win:      w
		}
	}
	return LiveLine{
		part:  riot.CurrentParticipant{
			riot_id:     'Puño Ciego#FAKE'
			champion_id: champion
		}
		games: games
	}
}

fn test_live_helpers() {
	en := i18n.new(i18n.english)
	es := i18n.new(i18n.latam_spanish)
	assert short_rank(riot.LeagueEntry{ tier: 'EMERALD', rank: 'II', league_points: 67 }, es) == 'E2 · 67 LP'
	assert short_rank(riot.LeagueEntry{ tier: 'MASTER', rank: 'I', league_points: 120 }, en) == 'M · 120 LP'
	now := time.unix(2_000_000_000)
	g := riot.CurrentGame{
		game_start_time: now.unix_milli() - 760_000
		game_length:     700
	}
	assert live_clock(g, now) == '12:40'
	assert live_clock(riot.CurrentGame{ game_length: 65 }, now) == '1:05'
	assert live_clock(riot.CurrentGame{}, now) == ''
	skewed := riot.CurrentGame{
		game_start_time: now.unix_milli() - 6 * 3600_000
		game_length:     422
	}
	assert live_clock(skewed, now) == '7:02', 'a clock that is off falls back to gameLength'
	lines := [
		LiveLine{
			entry: riot.LeagueEntry{
				tier:          'EMERALD'
				rank:          'I'
				league_points: 0
			}
		},
		LiveLine{
			entry: riot.LeagueEntry{
				tier:          'EMERALD'
				rank:          'III'
				league_points: 0
			}
		},
		LiveLine{},
	]
	assert live_average(lines, en) == 'Emerald II'
	assert live_average([LiveLine{}], en) == ''
	// 4 of 6 games on the champion, and 4 wins in a row.
	trick := live_line(64, [true, true, true, true], [false, false])
	got := live_insights([trick], StaticLook{}, es)
	assert got.len == 2, got.str()
	assert got[0].starts_with('Puño Ciego juega #64 en el 67'), got[0]
	assert got[1] == 'Puño Ciego lleva 4 victorias seguidas', got[1]
	assert live_insights([live_line(1, [true], [])], StaticLook{}, es).len == 0
}

fn cmp_args(s LookupSetup) string {
	nine := 'fake-puuid-009-' + 'x'.repeat(60)
	return json2.encode(CompareArgs{
		a: ProfileArgs{
			platform:  'kr'
			game_name: s.name
			tag_line:  s.tag
			puuid:     s.puuid
		}
		b: ProfileArgs{
			platform:  'kr'
			game_name: 'Player 9'
			tag_line:  'FAKE'
			puuid:     nine
		}
	})
}

// /compare without someone to compare with answers at once, privately.
fn test_compare_needs_another_player() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	first := s.bot.handle_http(testing.command_interaction('compare', '[]', user_id: '7'),
		2 * time.second).body
	assert first.contains('Who to compare with'), first
	assert first.contains('"flags":64'), first
}

// One player alone, in any option, is compared with the caller; two, with each other.
fn test_compare_picks() ! {
	ana := ?discord.User(discord.User{ username: 'ana' })
	beto := ?discord.User(discord.User{ username: 'beto' })
	no_user := ?discord.User(none)
	no_id := ?string(none)
	id := ?string('Caro#KR1')
	assert compare_side(no_id, ana, no_id, no_user) == 'me ana'
	assert compare_side(id, no_user, no_id, no_user) == 'me Caro#KR1'
	assert compare_side(no_id, no_user, id, no_user) == 'me Caro#KR1'
	assert compare_side(no_id, no_user, no_id, beto) == 'me beto'
	assert compare_side(no_id, ana, no_id, beto) == 'ana beto'
	assert compare_side(no_id, ana, id, no_user) == 'ana Caro#KR1'
	assert compare_side(id, ana, no_id, no_user) == 'Caro#KR1 ana'
	assert compare_side(no_id, no_user, id, beto) == 'Caro#KR1 beto'
	assert compare_side(no_id, no_user, no_id, no_user) == 'nobody'
}

fn compare_side(riot_id ?string, user ?discord.User, other ?string, other_user ?discord.User) string {
	x, y := compare_picks(riot_id, user, other, other_user) or { return 'nobody' }
	name := fn (p ComparePick) string {
		if u := p.user {
			return u.username
		}
		return p.riot_id or { 'me' }
	}
	return '${name(x)} ${name(y)}'
}

// '/compare user:@someone' draws the card of the caller and that person.
fn test_compare_with_a_user() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	mut accounts := s.app.accounts
	for user, puuid in {
		u64(7): s.puuid
		9:      'fake-puuid-009-' + 'x'.repeat(60)
	} {
		accounts.link(store.LinkedAccount{
			discord_id: user
			puuid:      puuid
			platform:   'kr'
			game_name:  'P${user}'
			tag_line:   'FAKE'
		})!
	}
	options := '"options":[{"name":"user","type":6,"value":"9"}]'
	payload := testing.command_interaction('compare', '[{"name":"user","type":6,"value":"9"}]',
		user_id: '7'
	).replace(options, options +
		',"resolved":{"users":{"9":{"id":"9","username":"nine","discriminator":"0"}}}')
	first := s.bot.handle_http(payload, 2 * time.second).body
	assert first.contains('"type":5'), first
	card := s.api.wait(1, 15 * time.second) or { return error('no card') }.body
	assert card.contains('attachment://card.png'), card
	assert card.contains('**P7') && card.contains(' vs **P9'), card
}

// Both pages render from the two players' ranked games. The fixtures' Player 1 and Player 9
// were in two games: together once (a win), against each other once (Player 9 won).
fn test_compare_pages_and_head_to_head_consent() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	en := i18n.new(i18n.english)
	f := s.app.pagers['compare'] or { return error('compare is not paged') }
	args := cmp_args(s)
	off := f(args, 0, false, en)!
	assert off.image.width == 1200 && off.image.height == 675
	assert off.labels == ['Stats', 'Champions']
	assert off.summary.contains('50% (2 games)') && off.summary.contains('100% (2 games)'), off.summary
	champions := f(args, 1, false, en)!
	assert champions.image.height == 675
	// Consent: both linked, and both must agree.
	nine := 'fake-puuid-009-' + 'x'.repeat(60)
	assert !s.app.h2h_allowed(s.puuid, nine)
	mut accounts := s.app.accounts
	for user, puuid in {
		u64(1): s.puuid
		u64(9): nine
	} {
		accounts.link(store.LinkedAccount{
			discord_id: user
			puuid:      puuid
			platform:   'kr'
			game_name:  'P'
			tag_line:   'FAKE'
		})!
	}
	accounts.set_head_to_head(1, true)!
	assert !s.app.h2h_allowed(s.puuid, nine), 'one of the two agreed'
	accounts.set_head_to_head(9, true)!
	assert s.app.h2h_allowed(s.puuid, nine)
	on := f(args, 0, false, en)!
	assert on.image.png != off.image.png, 'the panel shows the record now'
	// The record itself, from the same games.
	mut rc := s.app.riot_client()!
	x := s.app.compare_player(mut rc, ProfileArgs{ platform: 'kr', puuid: s.puuid }, false)!
	y := s.app.compare_player(mut rc, ProfileArgs{ platform: 'kr', puuid: nine }, false)!
	h := stats.head_to_head(stats.meetings(x.games, y.games))
	assert h.a_wins == 0 && h.b_wins == 1
	assert h.together.wins == 1 && h.together.losses == 0
	// The games tracking stored are added, each once: one of those two, and an older one.
	mut ms := s.app.matches
	known := stats.meetings(x.games, y.games)[0].a.match_id
	for id in [known, 'KR_OLD'] {
		ms.save(store.StoredMatch{
			match_id:   id
			platform:   'kr'
			queue_id:   450
			game_start: time.now().add(-90 * 24 * time.hour)
			duration_s: 1200
		}, [
			store.PlayerGame{
				match_id: id
				puuid:    s.puuid
				team_id:  100
				win:      true
			},
			store.PlayerGame{
				match_id: id
				puuid:    nine
				team_id:  200
			},
		])!
	}
	all := stats.head_to_head(s.app.compare_meetings(json2.decode[CompareArgs](args)!, x.games,
		y.games))
	assert all.a_wins == 1 && all.b_wins == 1
	assert all.together == h.together
	assert f(args, 0, false, en)!.image.png != on.image.png, 'the panel shows the stored game'
}

fn test_compare_bars() {
	wr := compare_stat('Win rate', 0.54, 0.61, '54%', '61%', true)
	assert wr.lead == 1 && wr.fill_a == 0.54 && wr.fill_b == 0.61
	kda := compare_stat('KDA', 4.2, 2.1, '4.2', '2.1', false)
	assert kda.lead == 0 && kda.fill_a == 0.85 && kda.fill_b == 0.425
	tie := compare_stat('CS', 0, 0, '0', '0', false)
	assert tie.lead == -1 && tie.fill_a == 0
}

// Lane Check (#58): the fake server's ranked game has Sombra Arcana on Ahri (103) in mid against
// Sylas (517). With 1,200 aggregated games of that matchup, Ahri winning 60%, the DM names the
// opponent and the matchup; a game is sent once, and nothing is sent after opting out.
struct FakeDms {
mut:
	sent  []FeedMessage
	users []u64
}

fn (mut d FakeDms) dm(user u64, m FeedMessage) ! {
	d.users << user
	d.sent << m
}

fn lane_stats() &store.MemoryStats {
	mut st := store.new_memory_stats()
	for i in 0 .. 1200 {
		win := i % 5 < 3
		st.save(store.StatMatch{
			match_id: 'KR_${i}'
			platform: 'kr'
			patch:    '16.24'
		}, [
			store.StatPlayer{
				team:     100
				role:     'MIDDLE'
				champion: 103
				win:      win
				opponent: 517
				spells:   '4,14'
			},
			store.StatPlayer{
				team:     200
				role:     'MIDDLE'
				champion: 517
				win:      !win
				opponent: 103
			},
		]) or { panic(err) }
	}
	st.aggregate('16.24') or { panic(err) }
	return st
}

fn test_lane_check() ! {
	mut s := lk_setup()
	defer {
		s.close()
	}
	mut app := unsafe { s.app }
	app.statistics = lane_stats()
	puuid := 'fake-puuid-032-' + 'x'.repeat(75 - 15)
	mut accounts := app.accounts
	accounts.link(store.LinkedAccount{
		discord_id: 5
		puuid:      puuid
		platform:   'kr'
		game_name:  'Sombra Arcana'
		tag_line:   'FAKE'
	})!
	mut dms := &FakeDms{}
	mut lane := new_lane_checker(app, dms)
	assert lane.round(10)! == 0, 'nobody turned it on'
	accounts.set_lane_check(5, true)!
	assert lane.round(10)! == 1
	assert dms.users == [u64(5)]
	m := dms.sent[0]
	assert m.card.width == 1200 && m.card.height == render.height_default
	assert m.alt.starts_with('Your game started · Solo/Duo · Mid · '), m.alt
	assert m.alt.contains('Good matchup') && m.alt.contains('60.0% of 1,200 games'), m.alt
	assert lane.round(10)! == 0, 'one DM per game'
	accounts.set_lane_check(5, false)!
	accounts.set_lane_check(6, true)! // no account: never polled
	assert lane.round(10)! == 0
	assert dms.sent.len == 1
}

fn test_lane_check_command() {
	mut s := lk_setup()
	defer {
		s.close()
	}
	no_account := s.bot.handle_http(testing.command_interaction('lanecheck',
		'[{"name":"enabled","type":5,"value":true}]',
		user_id: '9'
	), 2 * time.second).body
	assert no_account.contains('Link a Riot account first'), no_account
	// Without LANE_CHECK the command is not offered at all.
	mut off_api := testing.new_transport()
	mut off_bot := testing.client(none, off_api)
	add_all(mut off_bot, &App{
		version: 'test'
		website: ''
		log:     obs.memory_logger()
		metrics: obs.new_metrics()
	})
	unknown := off_bot.handle_http(testing.command_interaction('lanecheck',
		'[{"name":"enabled","type":5,"value":true}]',
		user_id: '9'
	), 2 * time.second).body
	assert !unknown.contains('Link a Riot account first'), unknown
	mut accounts := s.app.accounts
	accounts.link(store.LinkedAccount{
		discord_id: 9
		puuid:      'p9'
		platform:   'kr'
		game_name:  'Nine'
		tag_line:   'KR1'
	}) or { panic(err) }
	on := s.bot.handle_http(testing.command_interaction('lanecheck',
		'[{"name":"enabled","type":5,"value":true}]',
		user_id: '9'
	), 2 * time.second).body
	assert on.contains('Lane Check is on') && on.contains('"flags":64'), on
	assert accounts.lane_check(9) or { false }
	off := s.bot.handle_http(testing.command_interaction('lanecheck',
		'[{"name":"enabled","type":5,"value":false}]',
		user_id: '9'
	), 2 * time.second).body
	assert off.contains('Lane Check is off'), off
	assert !(accounts.lane_check(9) or { true })
}
