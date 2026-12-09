module edge

import veyfert
import store
import veyfert.discord
import veyfert.testing

@[veyfert.Declare(name: 'ping', description: 'Pong')]
struct Ping {}

fn (p Ping) run(mut ctx veyfert.CommandContext) ! {
	ctx.write(content: 'pong')!
}

@[veyfert.Declare(name: 'pong', description: 'Ping')]
struct Pong {}

fn (p Pong) run(mut ctx veyfert.CommandContext) ! {
	ctx.write(content: 'ping')!
}

fn app_response() testing.Response {
	return testing.Response{
		body: '{"id":"99","name":"Atreus"}'
	}
}

fn puts(api &testing.Transport) []string {
	mut a := unsafe { api }
	return a.requests().filter(it.method == .put).map(it.url)
}

fn test_unchanged_commands_cause_no_upload() ! {
	mut kv := store.Kv(store.new_memory_kv())
	mut api1 := testing.new_transport(app_response(), testing.Response{
		body: '[]'
	})
	mut bot1 := testing.client(none, api1)
	bot1.commands.add(Ping{})
	assert register_commands(mut bot1, mut kv, Registration{})!
	assert puts(api1).len == 1

	// Another process (or the next deployment) with the same commands: no upload.
	mut api2 := testing.new_transport(app_response(), testing.Response{
		body: '[]'
	})
	mut bot2 := testing.client(none, api2)
	bot2.commands.add(Ping{})
	assert !register_commands(mut bot2, mut kv, Registration{})!
	assert puts(api2).len == 0

	// A changed command set uploads again.
	mut api3 := testing.new_transport(app_response(), testing.Response{
		body: '[]'
	})
	mut bot3 := testing.client(none, api3)
	bot3.commands.add(Ping{})
	bot3.commands.add(Pong{})
	assert register_commands(mut bot3, mut kv, Registration{})!
	assert puts(api3).len == 1
}

fn test_dev_environment_registers_to_the_test_guild_only() ! {
	mut kv := store.Kv(store.new_memory_kv())
	mut api := testing.new_transport(app_response(), testing.Response{
		body: '[]'
	})
	mut bot := testing.client(none, api)
	bot.commands.add(Ping{})
	assert register_commands(mut bot, mut kv, Registration{
		dev_guild: discord.Snowflake.parse('555')!
	})!
	urls := puts(api)
	assert urls.len == 1
	assert urls[0].contains('/applications/99/guilds/555/commands')
	assert !urls.any(it.ends_with('/applications/99/commands'))
}

fn test_a_held_lock_skips_registration() ! {
	mut kv := store.Kv(store.new_memory_kv())
	kv.set('atreus:commands:lock', 'other', 0)!
	mut api := testing.new_transport(app_response())
	mut bot := testing.client(none, api)
	bot.commands.add(Ping{})
	assert !register_commands(mut bot, mut kv, Registration{})!
	assert api.requests().len == 0
}
