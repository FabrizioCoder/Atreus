module commands

import i18n
import json2
import obs
import time
import veyfert
import veyfert.testing

// new_test_app is an App for tests: quiet logs and fresh metrics.
fn new_test_app() &App {
	return &App{
		version: '9.9.9'
		website: 'https://example.test'
		log:     obs.memory_logger()
		metrics: obs.new_metrics()
	}
}

// A process that forgets a store must not start: each one is named.
fn test_stores_left_in_memory_are_named() {
	new_test_app().check_stores() or {
		assert err.msg() == 'stores not configured: kv, accounts, guilds, snapshots, feeds, tracking, matches, statistics, rank_roles'
		return
	}
	assert false, 'every store is in memory'
}

fn in_locale(payload string, locale string) string {
	return payload.replace('"locale":"en-US"', '"locale":"${locale}"')
}

fn answer(mut bot veyfert.Client, payload string) string {
	return bot.handle_http(payload, 2 * time.second).body
}

fn test_about_shows_the_disclaimer_in_both_languages() {
	mut bot := testing.client(none, testing.new_transport())
	add_all(mut bot, new_test_app())
	en := answer(mut bot, testing.command_interaction('about', '[]'))
	assert en.contains("Atreus isn't endorsed by Riot Games")
	assert en.contains('9.9.9')
	assert en.contains('"parse":[]'), 'mentions must be disabled'
	es := answer(mut bot, in_locale(testing.command_interaction('about', '[]'), 'es-ES'))
	assert es.contains('Atreus no está respaldado por Riot Games')
	mx := answer(mut bot, in_locale(testing.command_interaction('about', '[]'), 'es-419'))
	assert mx.contains('Atreus no está respaldado por Riot Games')
}

// The English names and descriptions in @[veyfert.Declare] must equal the en catalog, and every
// command and option must have Spanish translations: the catalog is the source of truth.
fn test_uploaded_commands_match_the_catalog() ! {
	mut api := testing.new_transport(testing.Response{
		body: '{"id":"99","name":"Atreus"}'
	}, testing.Response{
		body: '[]'
	})
	mut bot := testing.client(none, api)
	add_all(mut bot, new_test_app())
	bot.upload_commands()!
	put := api.requests().filter(it.method == .put)
	assert put.len == 1
	en := i18n.new(i18n.english)
	es := i18n.new(i18n.spanish)
	for cmd in json2.decode[json2.Any](put[0].body)!.as_array() {
		c := cmd.as_map()
		name := c['name']!.str()
		assert en.t('cmd.${name}.name', {}) == name, 'cmd.${name}.name'
		assert en.t('cmd.${name}.description', {}) == c['description']!.str(), 'cmd.${name}.description'
		check_localized(c, 'cmd.${name}', es)
	}
}

// The commands that need the bot in the server: they post in its channels, manage its roles or
// store its settings.
const server_only = ['settings', 'track', 'alerts', 'leaderboard', 'duo', 'rankroles']

// Every command says where it works (#74): without Contexts, Discord does not offer it in DMs
// with other people. A server-only command is not offered by a user install either, which runs
// in servers Atreus is not in.
fn test_commands_declare_where_they_work() ! {
	mut api := testing.new_transport(testing.Response{
		body: '{"id":"99","name":"Atreus"}'
	}, testing.Response{
		body: '[]'
	})
	mut bot := testing.client(none, api)
	add_all(mut bot, &App{
		version:    'test'
		website:    ''
		log:        obs.memory_logger()
		metrics:    obs.new_metrics()
		lane_check: true
	})
	bot.upload_commands()!
	put := api.requests().filter(it.method == .put)
	assert put.len == 1
	mut limited := []string{}
	for cmd in json2.decode[json2.Any](put[0].body)!.as_array() {
		c := cmd.as_map()
		name := c['name']!.str()
		contexts := (c['contexts'] or { json2.Any('') }).str()
		installs := (c['integration_types'] or { json2.Any('') }).str()
		if name in server_only {
			limited << name
			assert contexts == '[0]', '${name}: ${contexts}'
			assert installs == '[0]', '${name}: ${installs}'
		} else {
			assert contexts == '[0,1,2]', '${name} needs Contexts: ${contexts}'
			assert installs == '[0,1]', '${name} needs Integrations: ${installs}'
		}
	}
	assert limited.len == server_only.len, limited.str()
}

fn check_localized(c map[string]json2.Any, key string, es i18n.Translator) {
	names := (c['name_localizations'] or { json2.Any(map[string]json2.Any{}) }).as_map()
	descs := (c['description_localizations'] or { json2.Any(map[string]json2.Any{}) }).as_map()
	assert (names['es-ES'] or { json2.Any('') }).str() == es.t('${key}.name', {}), '${key}.name es-ES'
	if 'description' in c && c['description']!.str() != '' {
		assert (descs['es-ES'] or { json2.Any('') }).str() == es.t('${key}.description', {}), '${key}.description es-ES'
	}
	if opts := c['options'] {
		for o in opts.as_array() {
			om := o.as_map()
			check_localized(om, '${key}.opt.${om['name']!.str()}', es)
		}
	}
}
