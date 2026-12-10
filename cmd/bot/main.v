// bot runs the gateway shards of one process and answers commands. Configuration comes from
// the environment (see .env.example and docs/configuration.md).
module main

import commands
import config
import edge
import json2
import obs
import render
import staticdata
import store
import time
import v.vmod
import veyfert
import veyfert.cache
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
	mut topology := edge.topology_from_env()!
	redis_url := config.secret('REDIS_URL')!
	mut redis := store.connect_redis(redis_url.reveal(), config.int_or('REDIS_POOL', 8)!)!
	mut sessions := edge.new_session_store(redis)
	// A process that runs every shard resumes with the total it saved; resharding follows the
	// recommendation afterwards. A range keeps its own total.
	if topology.is_all() {
		if total := sessions.saved_total() {
			topology = edge.Topology{
				start: 0
				end:   total
				total: total
			}
		}
	}
	saved := if topology.is_all() {
		[]veyfert.ShardSession{}
	} else {
		sessions.load(topology.total,
			topology.ids())
	}
	mut metrics := obs.new_metrics()
	// Static data: the worker keeps it current. A bot that starts on an empty store fetches it
	// once, so cards have their images (#20).
	renderer := render.new_renderer()!
	mut static_store := staticdata.new_store(config.get_or('STATIC_DIR', 'data/static'))
	if static_store.current() == none {
		mut syncer := staticdata.new_syncer(mut static_store, staticdata.http_fetch, staticdata.SyncOptions{
			prepare: fn [renderer] (kind string, data []u8, dst string) ! {
				renderer.prepare_image(kind, data, dst)!
			}
		})
		spawn fn [mut syncer, log, mut metrics] () {
			syncer.sync_logged(log, mut metrics)
		}()
	}
	app := &commands.App{
		version: manifest.version
		website: config.get_or('ATREUS_WEBSITE', 'https://github.com/FabrizioCoder/Atreus')
		log:     log
		metrics: metrics
		kv:      store.Kv(redis)
	}

	// Intents: only `guilds` (channels, roles and guild join/leave for feed channels and rank
	// roles). No privileged intent is needed; see docs/configuration.md#intents.
	mut bot := veyfert.new_client(
		token:    token.reveal()
		intents:  .guilds
		shards:   topology.range()
		sessions: saved
		cache:    edge.cache_options(cache.Adapter(edge.new_redis_cache_adapter(redis, log)))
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
	server.ready('redis', fn [mut redis] () (bool, string) {
		redis.ping() or { return false, err.msg() }
		return true, 'ping'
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
		'resuming': json2.Any(saved.len)
	})

	if config.bool_or('REGISTER_COMMANDS', false)! {
		guild := config.get('DISCORD_TEST_GUILD_ID')
		uploaded := edge.register_commands(mut bot, mut redis, edge.Registration{
			dev_guild: if g := guild { discord.Snowflake.parse(g)! } else { none }
		})!
		log.info('commands registered', {
			'uploaded': json2.Any(uploaded)
		})
	}

	stop_saving := chan bool{}
	sessions.keep_saving(mut bot, 5 * time.second, stop_saving)

	spawn fn [mut bot, log] () {
		reason := obs.wait_shutdown()
		log.info('shutting down', {
			'reason': json2.Any(reason)
		})
		bot.stop()
	}()
	bot.run()!
	stop_saving.close()
	// stop() left the sessions resumable: save them for the next start.
	sessions.save(edge.current_total(bot), bot.sessions()) or {
		log.warn('could not save gateway sessions', obs.err_fields(err))
	}
	server.close()
	log.info('stopped', {})
}
