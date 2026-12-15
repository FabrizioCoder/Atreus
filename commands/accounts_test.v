module commands

import obs
import store
import time
import veyfert
import veyfert.discord
import veyfert.testing

fn at_app() &App {
	return &App{
		version: 'test'
		website: ''
		log:     obs.memory_logger()
		metrics: obs.new_metrics()
		kv:      store.new_memory_kv()
	}
}

fn at_bot(app &App, api &testing.Transport) &veyfert.Client {
	mut bot := testing.client(none, api)
	install_defaults(mut bot, app)
	add_all(mut bot, app)
	return bot
}

fn at_link(app &App, user u64, puuid string, platform string, name string) {
	mut accounts := app.accounts
	accounts.link(store.LinkedAccount{
		discord_id: user
		puuid:      puuid
		platform:   platform
		game_name:  name
		tag_line:   'LAN'
	}) or { panic(err) }
}

fn at_ask(mut bot veyfert.Client, payload string) string {
	return bot.handle_http(payload, 2 * time.second).body
}

// Commands use the Riot ID typed, or else the primary account (#26).
fn test_target_defaults_to_the_primary_account() ! {
	app := at_app()
	me := InteractionInfo{
		user_id:  '7'
		guild_id: '30'
	}
	app.target_of(none, none, me) or { assert err.msg() == 'account.none' }
	at_link(app, 7, 'p-main', 'la1', 'Main')
	at_link(app, 7, 'p-smurf', 'euw1', 'Smurf')
	t := app.target_of(none, none, me)!
	assert t.puuid == 'p-main' && t.platform == .la1
	// A linked Riot ID keeps its own region.
	s := app.target_of('smurf#lan', none, me)!
	assert s.puuid == 'p-smurf' && s.platform == .euw1
	// Someone else's Riot ID needs a region: the option, or the server's default.
	app.target_of('Other#LAN', none, me) or { assert err.msg() == 'link.region_needed' }
	mut guilds := app.guilds
	guilds.save(store.GuildSettings{
		guild_id:         30
		default_platform: 'la2'
	})!
	o := app.target_of('Other#LAN', none, me)!
	assert o.platform == .la2 && o.puuid == ''
	k := app.target_of('Other#LAN', Region.kr, me)!
	assert k.platform == .kr
}

fn test_accounts_lists_and_changes_the_primary() ! {
	app := at_app()
	at_link(app, 7, 'p-main', 'la1', 'Main')
	at_link(app, 7, 'p-smurf', 'euw1', 'Smurf')
	mut api := testing.new_transport()
	mut bot := at_bot(app, api)
	out := at_ask(mut bot, testing.command_interaction('accounts', '[]'))
	assert out.contains('Your Riot accounts') && out.contains('(2 of 10)'), out
	assert out.contains('Main\\\\#LAN') || out.contains('Main\\#LAN'), out
	assert out.contains('ac:p:7') && out.contains('"flags":32832'), 'private, components v2: ${out}'
	picked := at_ask(mut bot, testing.component_interaction('ac:p:7', ['p-smurf']))
	assert picked.contains('"type":7'), picked
	mut accounts := app.accounts
	assert accounts.accounts(7)![0].puuid == 'p-smurf'
	// Someone else's list cannot be changed.
	other := at_ask(mut bot, testing.component_interaction('ac:p:7', ['p-main'], user_id: '8'))
	assert other.contains('belong to whoever ran the command')
	assert accounts.accounts(7)![0].puuid == 'p-smurf'
}

fn test_unlink_removes_one_account_and_promotes_another() ! {
	app := at_app()
	at_link(app, 7, 'p-main', 'la1', 'Main')
	at_link(app, 7, 'p-smurf', 'euw1', 'Smurf')
	mut api := testing.new_transport()
	mut bot := at_bot(app, api)
	out := at_ask(mut bot, testing.command_interaction('unlink', '[{"name":"riot_id","type":3,"value":"main#lan"}]'))
	assert out.contains('is no longer linked') && out.contains('primary account is now'), out
	mut accounts := app.accounts
	left := accounts.accounts(7)!
	assert left.len == 1 && left[0].puuid == 'p-smurf' && left[0].is_primary
	none_left := at_ask(mut bot, testing.command_interaction('unlink', '[{"name":"riot_id","type":3,"value":"Nope#LAN"}]'))
	assert none_left.contains('is not linked to your account'), none_left
	suggested := at_ask(mut bot, testing.autocomplete_interaction('unlink', '[{"name":"riot_id","type":3,"value":"smu","focused":true}]'))
	assert suggested.contains('Smurf#LAN'), suggested
}

fn test_language_choice_beats_the_discord_locale() ! {
	app := at_app()
	mut api := testing.new_transport()
	mut bot := at_bot(app, api)
	set := at_ask(mut bot, testing.command_interaction('language', '[{"name":"language","type":3,"value":"es"}]'))
	assert set.contains('Atreus te responde en español'), set
	about := at_ask(mut bot, testing.command_interaction('about', '[]'))
	assert about.contains('no está respaldado'), 'en-US client, Spanish answer: ${about}'
	back := at_ask(mut bot, testing.command_interaction('language', '[{"name":"language","type":3,"value":"auto"}]'))
	assert back.contains('Atreus follows the server language'), back
	assert at_ask(mut bot, testing.command_interaction('about', '[]')).contains("isn't endorsed")
}

fn test_server_language_applies_to_everyone() ! {
	app := at_app()
	mut guilds := app.guilds
	guilds.save(store.GuildSettings{
		guild_id: 30
		locale:   'es'
	})!
	mut api := testing.new_transport()
	mut bot := at_bot(app, api)
	assert at_ask(mut bot, testing.command_interaction('about', '[]')).contains('no está respaldado')
}

const admin = testing.From{
	member_permissions: discord.Permissions.manage_guild
}

fn settings_payload(options string, from testing.From) string {
	// A channel option arrives with the channel in `resolved`.
	return testing.command_interaction('settings', options, from).replace('"options":${options}',
		'"options":${options},"resolved":{"channels":{"301":{"id":"301","type":0,"name":"feeds"},"302":{"id":"302","type":2,"name":"voice"}}}')
}

// settings_edit runs /settings and returns the edit that answers it.
fn settings_edit(mut bot veyfert.Client, mut api testing.Transport, options string, from testing.From) string {
	patches := api.requests().filter(it.method == .patch).len
	first := at_ask(mut bot, settings_payload(options, from))
	if !first.contains('"type":5') {
		return first
	}
	deadline := time.now().add(5 * time.second)
	for time.now() < deadline {
		edits := api.requests().filter(it.method == .patch)
		if edits.len > patches {
			return edits.last().body
		}
		time.sleep(10 * time.millisecond)
	}
	return ''
}

fn test_settings_need_manage_server() ! {
	app := at_app()
	mut api := testing.new_transport()
	mut bot := at_bot(app, api)
	out := at_ask(mut bot, settings_payload('[{"name":"region","type":3,"value":"euw"}]',
		testing.From{}))
	assert out.contains('You need the') && out.contains('Manage Server'), out
	mut guilds := app.guilds
	assert guilds.settings(30)!.default_platform == ''
}

fn test_settings_save_language_and_region() ! {
	app := at_app()
	mut api := testing.new_transport()
	mut bot := at_bot(app, api)
	out := settings_edit(mut bot, mut api, '[{"name":"language","type":3,"value":"es"},{"name":"region","type":3,"value":"euw"}]',
		admin)
	assert out.contains('Ajustes guardados') && out.contains('EUW'), out
	mut guilds := app.guilds
	s := guilds.settings(30)!
	assert s.locale == 'es' && s.default_platform == 'euw1'
}

fn test_settings_reject_channels_the_bot_cannot_post_in() ! {
	app := at_app()
	// The notice in the channel is refused; the answer itself goes through.
	mut api := testing.new_transport(testing.Response{
		status: 403
		body:   '{"message":"Missing Access","code":50001}'
	}, testing.Response{})
	mut bot := at_bot(app, api)
	out := settings_edit(mut bot, mut api, '[{"name":"feed_channel","type":7,"value":"301"}]',
		admin)
	assert out.contains('cannot post in <#301>'), out
	mut guilds := app.guilds
	assert guilds.settings(30)!.feed_channel_id == 0
}

fn test_settings_accept_a_writable_text_channel() ! {
	app := at_app()
	mut api := testing.new_transport()
	mut bot := at_bot(app, api)
	out := settings_edit(mut bot, mut api, '[{"name":"feed_channel","type":7,"value":"301"}]',
		admin)
	assert out.contains('Settings saved') && out.contains('<#301>'), out
	posted := api.requests().filter(it.method == .post && it.url.contains('/channels/301/messages'))
	assert posted.len == 1 && posted[0].body.contains('post match and rank feeds')
	mut guilds := app.guilds
	assert guilds.settings(30)!.feed_channel_id == 301
	off := settings_edit(mut bot, mut api, '[{"name":"feed_off","type":5,"value":true}]', admin)
	assert off.contains('Settings saved'), off
	assert guilds.settings(30)!.feed_channel_id == 0
}

fn test_settings_reject_other_channel_kinds() ! {
	app := at_app()
	mut api := testing.new_transport()
	mut bot := at_bot(app, api)
	out := settings_edit(mut bot, mut api, '[{"name":"feed_channel","type":7,"value":"302"}]',
		admin)
	assert out.contains('is not a text or announcement channel'), out
}

// alerts_edit runs /alerts with `options` and returns the edit that answers it.
fn alerts_edit(mut bot veyfert.Client, mut api testing.Transport, options string, from testing.From) string {
	payload := testing.command_interaction('alerts', options, from).replace('"options":${options}',
		'"options":${options},"resolved":{"channels":{"301":{"id":"301","type":0,"name":"feeds"},"302":{"id":"302","type":2,"name":"voice"}}}')
	patches := api.requests().filter(it.method == .patch).len
	first := at_ask(mut bot, payload)
	if !first.contains('"type":5') {
		return first
	}
	deadline := time.now().add(5 * time.second)
	for time.now() < deadline {
		edits := api.requests().filter(it.method == .patch)
		if edits.len > patches {
			return edits.last().body
		}
		time.sleep(10 * time.millisecond)
	}
	return ''
}

// /alerts (#38, #41, #37): one channel per kind of post, set and turned off by Manage Server.
fn test_alerts_set_change_and_turn_off() ! {
	app := at_app()
	mut guilds := app.guilds
	guilds.save(store.GuildSettings{
		guild_id:         30
		default_platform: 'la1'
	})!
	mut api := testing.new_transport()
	mut bot := at_bot(app, api)
	denied := alerts_edit(mut bot, mut api, '[]', testing.From{})
	assert denied.contains('Manage Server'), denied
	list := alerts_edit(mut bot, mut api, '[]', admin)
	assert list.contains('Riot status: off') && list.contains('Patch notes: off'), list
	need := alerts_edit(mut bot, mut api, '[{"name":"feed","type":3,"value":"rotation"}]', admin)
	assert need.contains('Pick a channel'), need
	// The server's default region, then a new one with the same channel.
	set := alerts_edit(mut bot, mut api, '[{"name":"feed","type":3,"value":"status"},{"name":"channel","type":7,"value":"301"}]',
		admin)
	assert set.contains('Saved.') && set.contains('Riot status: <#301> (LAN)'), set
	hello := api.requests().filter(it.method == .post && it.url.contains('/channels/301/messages'))
	assert hello.len == 1 && hello[0].body.contains('LAN incidents and maintenance'), '${hello.len}'
	mut feeds := app.feeds
	mut got := feeds.feeds_of(store.feed_status)!
	assert got.len == 1 && got[0].channel_id == 301 && got[0].platform == 'la1'
	assert got[0].created_by == 7 && got[0].locale == 'en-US'
	moved := alerts_edit(mut bot, mut api, '[{"name":"feed","type":3,"value":"status"},{"name":"region","type":3,"value":"euw"}]',
		admin)
	assert moved.contains('<#301> (EUW)'), moved
	got = feeds.feeds_of(store.feed_status)!
	assert got[0].platform == 'euw1' && got[0].channel_id == 301
	voice := alerts_edit(mut bot, mut api, '[{"name":"feed","type":3,"value":"patchnotes"},{"name":"channel","type":7,"value":"302"}]',
		admin)
	assert voice.contains('is not a text or announcement channel'), voice
	assert feeds.feeds_of(store.feed_patch)!.len == 0
	off := alerts_edit(mut bot, mut api, '[{"name":"feed","type":3,"value":"status"},{"name":"off","type":5,"value":true}]',
		admin)
	assert off.contains('Riot status: turned off.') && off.contains('Riot status: off'), off
	assert feeds.feeds_of(store.feed_status)!.len == 0
}

// /privacy turns head-to-head in /compare on and off (#39); only its owner can.
fn test_privacy_head_to_head_toggle() ! {
	app := at_app()
	at_link(app, 7, 'p-main', 'la1', 'Main')
	mut accounts := app.accounts
	mut api := testing.new_transport()
	mut bot := at_bot(app, api)
	shown := at_ask(mut bot, testing.command_interaction('privacy', '[]'))
	assert shown.contains('pv:h1:7') && shown.contains('off'), shown
	other := at_ask(mut bot, testing.component_interaction('pv:h1:7', [], user_id: '8'))
	assert other.contains('belong to whoever ran the command')
	assert !accounts.head_to_head(7)!
	on := at_ask(mut bot, testing.component_interaction('pv:h1:7', []))
	assert on.contains('pv:h0:7') && on.contains('on.'), on
	assert accounts.head_to_head(7)!
	at_ask(mut bot, testing.component_interaction('pv:h0:7', []))
	assert !accounts.head_to_head(7)!
}

// /privacy turns being suggested by /duo on and off (#78), apart from head-to-head.
fn test_privacy_duo_toggle() ! {
	app := at_app()
	at_link(app, 7, 'p-main', 'la1', 'Main')
	mut accounts := app.accounts
	mut api := testing.new_transport()
	mut bot := at_bot(app, api)
	shown := at_ask(mut bot, testing.command_interaction('privacy', '[]'))
	assert shown.contains('pv:u1:7') && shown.contains('Appear in /duo'), shown
	at_ask(mut bot, testing.component_interaction('pv:u1:7', [], user_id: '8'))
	assert !accounts.duo_visible(7)!
	on := at_ask(mut bot, testing.component_interaction('pv:u1:7', []))
	assert on.contains('pv:u0:7') && on.contains('pv:h1:7'), on
	assert accounts.duo_visible(7)! && !accounts.head_to_head(7)!
	at_ask(mut bot, testing.component_interaction('pv:u0:7', []))
	assert !accounts.duo_visible(7)!
}

// Deleting removes every account, the language and the cached locale (#28).
fn test_privacy_deletes_everything_after_confirming() ! {
	app := at_app()
	at_link(app, 7, 'p-main', 'la1', 'Main')
	at_link(app, 7, 'p-smurf', 'euw1', 'Smurf')
	mut accounts := app.accounts
	accounts.set_locale(7, 'es')!
	mut api := testing.new_transport()
	mut bot := at_bot(app, api)
	shown := at_ask(mut bot, testing.command_interaction('privacy', '[]'))
	assert shown.contains('Qué guarda Atreus') && shown.contains('pv:d:7'), shown
	ask := at_ask(mut bot, testing.component_interaction('pv:d:7', []))
	assert ask.contains('No se puede deshacer') && ask.contains('pv:y:7'), ask
	other := at_ask(mut bot, testing.component_interaction('pv:y:7', [], user_id: '8'))
	assert other.contains('belong to whoever ran the command')
	assert accounts.accounts(7)!.len == 2, 'nobody else can delete it'
	done := at_ask(mut bot, testing.component_interaction('pv:y:7', []))
	assert done.contains('2 linked accounts'), 'in English now: the preference is gone: ${done}'
	assert accounts.accounts(7)!.len == 0
	assert accounts.locale(7)! == ''
	mut kv := app.kv
	cached := kv.get(locale_key('7'))!
	assert !cached.found || cached.value == '', 'no language left in the cache'
}
