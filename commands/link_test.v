module commands

import json2
import obs
import os
import render
import riot
import riot.fake
import store
import time
import veyfert
import veyfert.testing

const lt_fixtures = os.join_path(os.dir(os.dir(@FILE)), 'riot', 'fake', 'fixtures')

struct LinkSetup {
mut:
	app    &App
	server &fake.Server
	bot    &veyfert.Client
	api    &testing.Transport
	name   string // the recorded Riot ID, on kr
	tag    string
	puuid  string
}

fn lt_setup() LinkSetup {
	mut server := fake.start(lt_fixtures) or { panic(err) }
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
		version:  'test'
		website:  ''
		log:      obs.memory_logger()
		metrics:  obs.new_metrics()
		kv:       kv
		riot:     rc
		renderer: render.new_renderer() or { panic(err) }
	}
	mut api := testing.new_transport()
	mut bot := testing.client(none, api)
	install_defaults(mut bot, app)
	add_all(mut bot, app)
	dir := os.join_path(lt_fixtures, 'asia', 'riot', 'account', 'v1', 'accounts', 'by-riot-id')
	name := os.ls(dir) or { panic(err) }[0]
	tag := (os.ls(os.join_path(dir, name)) or { panic(err) })[0].all_before('.json')
	acc := json2.decode[riot.Account](os.read_file(os.join_path(dir, name, tag + '.json')) or {
		panic(err)
	}) or { panic(err) }
	return LinkSetup{
		app:    app
		server: server
		bot:    bot
		api:    api
		name:   name
		tag:    tag
		puuid:  acc.puuid
	}
}

fn (mut s LinkSetup) close() {
	s.server.close()
}

// lt_run sends `/link` and returns the deferral, then the edit that answers it.
fn (mut s LinkSetup) lt_run(user string) (string, string) {
	before := s.api.requests().len
	first := s.bot.handle_http(testing.command_interaction('link',
		'[{"name":"riot_id","type":3,"value":"${s.name}#${s.tag}"},{"name":"region","type":3,"value":"kr"}]',
		user_id: user
	), 2 * time.second).body
	edit := s.api.wait(before + 1, 10 * time.second) or { panic('no edit') }
	return first, edit.body
}

fn (mut s LinkSetup) lt_click(id string, user string) (string, string) {
	before := s.api.requests().len
	first := s.bot.handle_http(testing.component_interaction(id, [], user_id: user), 2 * time.second).body
	next := s.api.wait(before + 1, 10 * time.second) or { return first, '' }
	return first, next.body
}

fn (mut s LinkSetup) equip(icon int) {
	s.server.fail(fake.Fault{
		prefix: '/kr/lol/summoner'
		status: 200
		times:  -1
		body:   '{"puuid":"${s.puuid}","profileIconId":${icon},"summonerLevel":30}'
	})
}

// The whole flow: a challenge with a starter icon the player does not have, a refused check
// while the icon is wrong, then the link once Riot shows the icon (#25).
fn test_link_succeeds_only_after_the_icon_matches() ! {
	mut s := lt_setup()
	defer {
		s.close()
	}
	first, card := s.lt_run('7')
	assert first.contains('"type":5'), 'deferred'
	assert first.contains('"flags":64'), 'private'
	assert card.contains('lk:v:7') && card.contains('lk:c:7'), card
	assert card.contains('attachment://link.png')
	assert card.contains('<t:'), 'a live countdown'
	mut accounts := s.app.accounts
	c, live := accounts.challenge(7)!
	assert live && c.puuid == s.puuid && c.platform == 'kr'
	assert c.icon_id >= 0 && c.icon_id < starter_icons && c.icon_id != 6, 'a starter icon the player lacks'
	assert c.expires_at > time.now().add(19 * time.minute)
	// Still the old icon: refused, with a way to start over.
	_, wrong := s.lt_click('lk:v:7', '7')
	assert wrong.contains('Riot still shows icon #6') && wrong.contains('lk:n:7'), wrong
	// Components V2, so New challenge can turn it into a challenge.
	assert wrong.contains('"flags":32832') && wrong.contains('{"type":10,'), wrong
	assert accounts.accounts(7)!.len == 0
	// Equipped: linked, and the challenge is spent.
	s.equip(c.icon_id)
	_, done := s.lt_click('lk:v:7', '7')
	assert done.contains('is now linked'), done
	// The challenge image goes; the new account's /profile summary takes its place.
	assert done.contains('"attachments":[{"id":"0","filename":"card.png"'), done
	assert done.contains('attachment://card.png') && !done.contains('link.png'), done
	mine := accounts.accounts(7)!
	assert mine.len == 1 && mine[0].puuid == s.puuid && mine[0].is_primary
	_, again := s.lt_click('lk:v:7', '7')
	assert again.contains('That challenge expired'), 'a challenge works once: ${again}'
}

fn test_link_challenges_expire() ! {
	mut s := lt_setup()
	defer {
		s.close()
	}
	mut accounts := s.app.accounts
	accounts.open_challenge(store.Challenge{
		discord_id: 7
		puuid:      s.puuid
		platform:   'kr'
		game_name:  s.name
		tag_line:   s.tag
		icon_id:    3
		expires_at: time.now().add(-time.second)
	})!
	s.equip(3)
	_, out := s.lt_click('lk:v:7', '7')
	assert out.contains('That challenge expired') && out.contains('lk:n:7'), out
	assert accounts.accounts(7)!.len == 0, 'an expired challenge never links'
}

fn test_link_buttons_belong_to_their_user() ! {
	mut s := lt_setup()
	defer {
		s.close()
	}
	s.lt_run('7')
	mut accounts := s.app.accounts
	c, _ := accounts.challenge(7)!
	s.equip(c.icon_id)
	first, _ := s.lt_click('lk:v:7', '8')
	assert first.contains('belong to whoever ran the command'), first
	assert accounts.accounts(8)!.len == 0 && accounts.accounts(7)!.len == 0
}

fn test_new_challenge_restarts_for_the_same_account() ! {
	mut s := lt_setup()
	defer {
		s.close()
	}
	s.lt_run('7')
	mut accounts := s.app.accounts
	accounts.close_challenge(7)!
	_, out := s.lt_click('lk:n:7', '7')
	assert out.contains('lk:v:7') && out.contains('"attachments":[{"id":"0","filename":"link.png"'), out
	_, live := accounts.challenge(7)!
	assert live
}

fn test_link_refuses_an_account_someone_else_has() ! {
	mut s := lt_setup()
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
	_, out := s.lt_run('7')
	assert out.contains('is linked to another Discord user'), out
	_, open := accounts.challenge(7)!
	assert !open
}

// Each Verify reads Riot without the cache, so a user gets a few a minute.
fn test_verify_is_rate_limited_per_user() ! {
	mut s := lt_setup()
	defer {
		s.close()
	}
	s.lt_run('7')
	mut last := ''
	for _ in 0 .. link_checks_per_minute + 1 {
		last, _ = s.lt_click('lk:v:7', '7')
	}
	assert last.contains('Slow down'), last
}

fn test_link_needs_a_region_outside_a_configured_server() ! {
	mut s := lt_setup()
	defer {
		s.close()
	}
	out := s.bot.handle_http(testing.command_interaction('link', '[{"name":"riot_id","type":3,"value":"${s.name}#${s.tag}"}]'),
		2 * time.second).body
	assert out.contains('Pick the region'), out
	mut guilds := s.app.guilds
	guilds.save(store.GuildSettings{
		guild_id:         30
		default_platform: 'kr'
	})!
	before := s.api.requests().len
	first := s.bot.handle_http(testing.command_interaction('link', '[{"name":"riot_id","type":3,"value":"${s.name}#${s.tag}"}]'),
		2 * time.second).body
	assert first.contains('"type":5'), 'the server default region applies'
	card := s.api.wait(before + 1, 10 * time.second) or { panic('no edit') }
	assert card.body.contains('lk:v:7'), card.body
}
