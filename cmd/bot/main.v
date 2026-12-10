// bot runs the gateway shards of one process and answers commands. Configuration comes from
// the environment (see .env.example and docs/configuration.md).
module main

import commands
import config
import edge
import json2
import obs
import time
import v.vmod
import veyfert
import veyfert.discord

const manifest = vmod.decode(@VMOD_FILE) or { vmod.Manifest{} }

fn main() {
	run() or {
		eprintln('bot: ${config.redact(err.msg())}')
		exit(1)
	}
}

fn run() ! {
	config.load_dotenv('.env')
	obs.trap_signals()
	log := obs.new_logger(obs.parse_level(config.get_or('LOG_LEVEL', 'info'))).with({
		'service': json2.Any('bot')
	})
	token := config.secret('DISCORD_TOKEN')!
	topology := edge.topology_from_env()!
	mut metrics := obs.new_metrics()
	app := &commands.App{
		version: manifest.version
		website: config.get_or('ATREUS_WEBSITE', 'https://github.com/FabrizioCoder/Atreus')
		log:     log
		metrics: metrics
	}

	// Intents: only `guilds` (channels, roles and guild join/leave for feed channels and rank
	// roles). No privileged intent is needed; see docs/configuration.md#intents.
	mut bot := veyfert.new_client(
		token:    token.reveal()
		intents:  .guilds
		shards:   topology.range()
		compress: true
		presence: discord.Presence{
			activities: [discord.Activity{
				name: 'League of Legends'
				kind: .watching
			}]
		}
	)
	commands.add_all(mut bot, app)

	mut health := edge.new_shard_health(topology.ids(), metrics)
	health.attach(mut bot)
	health.probe(mut bot, time.minute)
	mut server := obs.new_server(metrics)
	server.ready('shards', fn [mut health] () (bool, string) {
		return health.ready()
	})
	server.page('/health/shards', fn [mut health] () string {
		return health.json()
	})
	health_addr := config.get_or('HEALTH_ADDR', '127.0.0.1:9100')
	server.listen(health_addr)!
	log.info('starting', {
		'version':  json2.Any(manifest.version)
		'topology': json2.Any(topology.str())
		'health':   json2.Any(health_addr)
	})

	if config.bool_or('REGISTER_COMMANDS', false)! {
		guild := config.get('DISCORD_TEST_GUILD_ID')
		bot.upload_commands(
			guild_id:   if g := guild { discord.Snowflake.parse(g)! } else { none }
			cache_path: '.veyfert/commands.json'
		)!
	}

	spawn fn [mut bot, log] () {
		reason := obs.wait_shutdown()
		log.info('shutting down', {
			'reason': json2.Any(reason)
		})
		bot.stop()
	}()
	bot.run()!
	server.close()
	log.info('stopped', {})
}
