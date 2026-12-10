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
	assert guard_text(en, 'i18n:error.cooldown:seconds=12').contains('12 s')
	assert guard_text(en, 'plain reason') == 'plain reason'
}
