// bot runs the gateway shards of one process and answers commands. Configuration comes from
// the environment (see .env.example and docs/configuration.md).
module main

import commands
import config
import edge
import json2
import obs
import render
import riot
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
	// PostgreSQL: accounts, guild settings and the rest of the schema, migrated at start (#24).
	mut db := store.pg_from_env()!
	store.migrate_on_start(mut db, log)!
	// Static data: the worker keeps it current. A bot that starts on an empty store fetches it
	// once, so cards have their images (#20). Profile icons are fetched as cards need them.
	renderer := render.new_renderer()!
	mut static_store := staticdata.new_store(config.get_or('STATIC_DIR', 'data/static'))
	mut syncer := staticdata.new_syncer(mut static_store, staticdata.http_fetch, staticdata.SyncOptions{
		prepare: fn [renderer] (kind string, data []u8, dst string) ! {
			renderer.prepare_image(kind, data, dst)!
		}
	})
	if static_store.current() == none {
		spawn fn [mut syncer, log, mut metrics] () {
			syncer.sync_logged(log, mut metrics)
		}()
	}
	riot_client := riot.client_from_env(mut redis, log, metrics)!
	// Server names for the cards that show them (/leaderboard), over Discord's REST API.
	mut names := commands.new_discord_outbox(token.reveal())
	// Abuse controls (#64): cooldown scale, per-server budget and blocklists.
	limits := commands.parse_limits(config.get_or('COOLDOWN_SCALE', ''), config.int_or('GUILD_COMMANDS_PER_MINUTE',
		120)!, config.get_or('BLOCKED_USER_IDS', ''), config.get_or('BLOCKED_GUILD_IDS', ''))!
	app := &commands.App{
		lane_check:     config.bool_or('LANE_CHECK', false)!
		limits:         limits
		version:        manifest.version
		website:        config.get_or('ATREUS_WEBSITE', 'https://github.com/FabrizioCoder/Atreus')
		log:            log
		metrics:        metrics
		kv:             store.Kv(redis)
		accounts:       store.new_pg_accounts(db)
		guilds:         store.new_cached_guilds(store.new_pg_guilds(db), store.Kv(redis))
		snapshots:      store.new_pg_snapshots(db)
		statistics:     store.new_pg_stats(db)
		feeds:          store.new_pg_feeds(db)
		tracking:       store.new_pg_tracking(db)
		matches:        store.new_pg_matches(db)
		tracking_quota: config.int_or('TRACKING_QUOTA', 25)!
		riot:           riot_client
		renderer:       renderer
		icons:          syncer
		guild_name:     fn [mut names] (id u64) string {
			return names.guild_name(id)
		}
		rank_roles:     store.new_pg_rank_roles(db)
		role_api:       commands.RoleApi(names)
	}

	app.check_stores()!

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
	server.ready('postgres', fn [mut db] () (bool, string) {
		db.ping() or { return false, config.redact(err.msg()) }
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
	// The gateway is closed, so no new command arrives; let the running ones answer (#61).
	if !app.in_flight.drain(25 * time.second) {
		log.warn('shutdown left commands unanswered', {
			'running': json2.Any(app.in_flight.running())
		})
	}
	stop_saving.close()
	// stop() left the sessions resumable: save them for the next start.
	sessions.save(edge.current_total(bot), bot.sessions()) or {
		log.warn('could not save gateway sessions', obs.err_fields(err))
	}
	server.close()
	db.close()
	log.info('stopped', {})
}
