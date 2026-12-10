module commands

import i18n
import input
import obs
import time
import veyfert
import veyfert.discord
import veyfert.testing

@[veyfert.Declare(name: 'limited', description: 'Once a minute')]
struct Limited {
	app &App
mut:
	cd Cooldown
}

fn (l Limited) run(mut ctx veyfert.CommandContext) ! {
	reply(mut ctx, content: 'ran')!
}

@[veyfert.Declare(name: 'lookup', description: 'Reads a Riot ID')]
struct Lookup {
mut:
	riot_id string @[veyfert.Desc: 'Riot ID']
}

fn (mut l Lookup) check_options(mut ctx veyfert.CommandContext) ! {
	input.parse_riot_id(l.riot_id)!
}

fn (l Lookup) run(mut ctx veyfert.CommandContext) ! {
	reply(mut ctx, content: 'found')!
}

@[veyfert.Declare(name: 'broken', description: 'Always fails')]
struct Broken {}

fn (b Broken) run(mut ctx veyfert.CommandContext) ! {
	return error('connection refused to 10.0.0.5:5432')
}

fn quiet_app() &App {
	return &App{
		version: 'test'
		website: ''
		log:     obs.memory_logger()
		metrics: obs.new_metrics()
	}
}

fn localized(payload string, locale string) string {
	return payload.replace('"locale":"en-US"', '"locale":"${locale}"')
}

fn ask(mut bot veyfert.Client, payload string) string {
	return bot.handle_http(payload, 2 * time.second).body
}

fn defaults_bot(app &App) &veyfert.Client {
	mut bot := testing.client(none, testing.new_transport())
	install_defaults(mut bot, app)
	bot.commands.add(Limited{
		app: app
		cd:  cooldown(app, 1, time.minute)
	})
	bot.commands.add(Lookup{})
	bot.commands.add(Broken{})
	return bot
}

fn test_cooldown_is_shared_and_localized() {
	app := quiet_app()
	// Two processes, one store: the second process must see the first one's use.
	mut one := defaults_bot(app)
	mut two := defaults_bot(app)
	first := ask(mut one, testing.command_interaction('limited', '[]'))
	assert first.contains('ran')
	second := ask(mut two, localized(testing.command_interaction('limited', '[]'), 'es-ES'))
	assert second.contains('Más despacio'), second
	assert second.contains('"flags":64'), 'denials are private'
	assert !second.contains('i18n:'), 'the key must never reach the user'
}

fn test_bad_option_says_what_to_fix() {
	mut bot := defaults_bot(quiet_app())
	out := ask(mut bot, localized(testing.command_interaction('lookup', '[{"name":"riot_id","type":3,"value":"Faker"}]'),
		'es-419'))
	assert out.contains('Agrega el tag'), out
	assert out.contains('"parse":[]')
}

fn test_failed_command_hides_the_error() {
	app := quiet_app()
	mut bot := defaults_bot(app)
	out := ask(mut bot, testing.command_interaction('broken', '[]'))
	assert out.contains('Something went wrong') && out.contains('ref ')
	assert !out.contains('10.0.0.5'), 'internal errors must not reach users'
}

fn test_permission_names_are_translated() {
	es := i18n.new(i18n.spanish)
	perms := discord.Permissions.embed_links | discord.Permissions.attach_files
	got := permission_names(es, perms)
	assert got.contains('Insertar enlaces') && got.contains('Adjuntar archivos'), got
}

fn test_guard_text_reads_keys_and_args() {
	en := i18n.new(i18n.english)
	es := i18n.new(i18n.spanish)
	stop := deny_key('error.cooldown', {
		'seconds': '12'
	})
	if stop is veyfert.GuardStop {
		assert guard_text(en, stop).contains('12 s')
	} else {
		assert false, 'deny_key is a GuardStop'
	}
	// veyfert's own guards name their denials with their keys, which map to the catalog.
	builtin := veyfert.deny_key('cooldown', {
		'seconds': '3'
	}, 'Slow down: try again in 3 s.')
	if builtin is veyfert.GuardStop {
		assert guard_text(es, builtin).contains('3 s')
		assert guard_text(es, builtin).starts_with('Más despacio')
	} else {
		assert false
	}
	assert guard_text(en, veyfert.GuardStop{
		reason: 'plain reason'
	}) == 'plain reason'
}

// guarded_bot is defaults_bot behind the abuse guard that add_all installs (#64).
fn guarded_bot(app &App) &veyfert.Client {
	mut bot := testing.client(none, testing.new_transport())
	install_defaults(mut bot, app)
	bot.commands.use(AbuseGuard{
		app: app
	})
	bot.commands.add(Limited{
		app: app
		cd:  cooldown(app, 1, time.minute)
	})
	return bot
}

fn limited_app(l Limits) &App {
	return &App{
		version: 'test'
		website: ''
		log:     obs.memory_logger()
		metrics: obs.new_metrics()
		limits:  l
	}
}

fn limited_by(user string) string {
	return testing.command_interaction('limited', '[]', user_id: user)
}

// COOLDOWN_SCALE multiplies every per-user cooldown and never goes below one use.
fn test_cooldown_scale() {
	mut bot := guarded_bot(limited_app(scale: 2))
	assert ask(mut bot, limited_by('1')).contains('ran')
	assert ask(mut bot, limited_by('1')).contains('ran'), 'twice the uses'
	assert ask(mut bot, limited_by('1')).contains('Slow down')
	app := limited_app(scale: 0.1)
	assert Cooldown{
		app:  app
		uses: 5
		per:  time.minute
	}.allowed() == 1
	mut tight := guarded_bot(app)
	assert ask(mut tight, limited_by('1')).contains('ran')
	assert ask(mut tight, limited_by('1')).contains('Slow down')
}

// One server's members share a budget per minute, on top of their own cooldowns.
fn test_guild_budget() {
	mut bot := guarded_bot(limited_app(guild_per_minute: 2))
	assert ask(mut bot, limited_by('1')).contains('ran')
	assert ask(mut bot, limited_by('2')).contains('ran')
	busy := ask(mut bot, localized(limited_by('3'), 'es-ES'))
	assert busy.contains('Este servidor está usando Atreus mucho'), busy
	assert busy.contains('"flags":64')
	mut open := guarded_bot(limited_app(guild_per_minute: 0))
	for u in 1 .. 6 {
		assert ask(mut open, limited_by(u.str())).contains('ran'), '0 turns the budget off'
	}
}

// Blocked users and servers are refused before any command runs.
fn test_blocklists() {
	mut by_user := guarded_bot(limited_app(blocked_users: ['7']))
	out := ask(mut by_user, testing.command_interaction('limited', '[]'))
	assert out.contains('not available to you'), out
	assert !out.contains('ran')
	assert ask(mut by_user, limited_by('8')).contains('ran'), 'others are not affected'
	mut by_guild := guarded_bot(limited_app(blocked_guilds: ['30']))
	assert ask(mut by_guild, limited_by('8')).contains('not available to you')
}

fn test_parse_limits() ! {
	l := parse_limits(' 1.5 ', 60, '1, 2,,3', '')!
	assert l.scale == 1.5 && l.guild_per_minute == 60
	assert l.blocked_users == ['1', '2', '3'] && l.blocked_guilds.len == 0
	assert parse_limits('', 120, '', '')!.scale == 1.0
	if _ := parse_limits('0', 120, '', '') {
		assert false, 'a zero scale would allow nothing'
	}
	if _ := parse_limits('', -1, '', '') {
		assert false
	}
	if _ := parse_limits('', 0, 'abc', '') {
		assert false, 'IDs are numbers'
	}
}
