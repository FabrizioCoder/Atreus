// worker runs background work: tracking, the match crawler, the Data Dragon sync and scheduled
// posts. Configuration comes from the environment (see .env.example).
module main

import commands
import config
import jobs
import json2
import obs
import os
import render
import riot
import staticdata
import store
import time
import tracking
import v.vmod

const manifest = vmod.decode(@VMOD_FILE) or { vmod.Manifest{} }

fn main() {
	run() or {
		eprintln('worker: ${config.redact(err.msg())}')
		exit(1)
	}
}

fn run() ! {
	config.load_dotenv('.env')
	obs.trap_signals()
	log := obs.new_logger(obs.parse_level(config.get_or('LOG_LEVEL', 'info'))).with({
		'service': json2.Any('worker')
	})
	token := config.secret('DISCORD_TOKEN')!
	mut metrics := obs.new_metrics()
	mut redis := store.connect_redis(config.secret('REDIS_URL')!.reveal(), config.int_or('REDIS_POOL',
		4)!)!
	mut db := store.pg_from_env()!
	store.migrate_on_start(mut db, log)!
	mut server := obs.new_server(metrics)
	server.ready('postgres', fn [mut db] () (bool, string) {
		db.ping() or { return false, config.redact(err.msg()) }
		return true, 'ping'
	})
	server.ready('redis', fn [mut redis] () (bool, string) {
		redis.ping() or { return false, err.msg() }
		return true, 'ping'
	})
	health_addr := config.get_or('HEALTH_ADDR', '127.0.0.1:9101')
	server.listen(health_addr)!
	log.info('starting', {
		'version': json2.Any(manifest.version)
		'health':  json2.Any(health_addr)
	})

	// Data Dragon: a new patch is picked up within the hour (#20). Rank emblems are cropped by
	// the renderer as they are stored.
	r := render.new_renderer()!
	mut static_store := staticdata.new_store(config.get_or('STATIC_DIR', 'data/static'))
	mut syncer := staticdata.new_syncer(mut static_store, staticdata.http_fetch, staticdata.SyncOptions{
		prepare: fn [r] (kind string, data []u8, dst string) ! {
			r.prepare_image(kind, data, dst)!
		}
	})
	stop_sync := chan bool{}
	syncer.keep_synced(time.hour, log, mut metrics, stop_sync)
	// Retention (#28): expired link challenges, old snapshots and matches, finished jobs.
	stop_retention := chan bool{}
	spawn keep_retention(mut db, time.hour, log, mut metrics, stop_retention)

	// Server names for the cards that show them (/leaderboard), over Discord's REST API.
	mut names := commands.new_discord_outbox(token.reveal())
	// Channel feeds (/alerts): Riot status, patch notes, the free rotation and the weekly
	// leaderboard, posted over Discord's REST API with the cards the bot draws (#37, #38, #41,
	// #45).
	app := &commands.App{
		version:    manifest.version
		log:        log
		metrics:    metrics
		kv:         store.Kv(redis)
		accounts:   store.new_pg_accounts(db) // who is linked: rank roles, the panel, moments
		guilds:     store.new_pg_guilds(db)
		feeds:      store.new_pg_feeds(db)
		snapshots:  store.new_pg_snapshots(db) // the LP change on match alerts
		statistics: store.new_pg_stats(db)      // Lane Check's matchups (#58)
		tracking:   store.new_pg_tracking(db)
		matches:    store.new_pg_matches(db) // the live panel's recent games
		riot:       riot.client_from_env(mut redis, log, metrics)!
		renderer:   r
		icons:      syncer
		guild_name: fn [mut names] (id u64) string {
			return names.guild_name(id)
		}
		rank_roles: store.new_pg_rank_roles(db)
		role_api:   commands.RoleApi(names)
	}
	app.check_stores()!
	mut poster := commands.new_feed_poster(app, commands.new_discord_outbox(token.reveal()))
	stop_feeds := chan bool{}
	spawn poster.keep_posting(time.second * config.int_or('FEEDS_EVERY_SECONDS', 120)!,
		stop_feeds)

	// The job queue (#59): handlers come from tracking (#42) and the scheduled work after it.
	mut runner := jobs.new_runner(store.new_pg_jobs(db), jobs.RunnerOptions{
		worker:  '${os.hostname() or { 'worker' }}-${os.getpid()}'
		log:     log
		metrics: metrics
	})
	// Tracking (#42): due accounts are polled in their tier with the tracking share of the
	// request budget (#60); new matches and the notices they fan out to are jobs.
	riot_client := app.riot or { return error('worker: no Riot client') }
	// The budget guard (#52) stretches polling while a routing value's windows run full.
	mut guard := tracking.new_guard(fn [riot_client] (routing string) !f64 {
		return riot_client.usage(routing)!
	}, metrics: metrics)
	mut engine := tracking.new_engine(store.new_pg_tracking(db), store.new_pg_snapshots(db),
		store.new_pg_jobs(db), tracking.new_riot_source(riot_client),
		log:      log
		metrics:  metrics
		batch:    config.int_or('TRACKING_BATCH', 200)!
		matches:  app.matches
		slowdown: fn [guard] (platform string) f64 {
			return guard.slowdown(platform)
		}
	)
	engine.register(mut runner)
	// Match alerts (#43): one notice job per guild channel, posted with the /match card.
	mut alerts := commands.new_match_alerts(app, commands.new_discord_outbox(token.reveal()))
	runner.handle(tracking.notice_match, fn [mut alerts] (j store.Job) ! {
		alerts.handle(j)!
	})
	// Server moments (#77): one job per match and guild whose members shared it.
	mut moments := commands.new_feed_poster(app, commands.new_discord_outbox(token.reveal()))
	runner.handle(tracking.notice_moment, fn [mut moments] (j store.Job) ! {
		moments.handle_moment(j)!
	})
	stop_tracking := chan bool{}
	spawn guard.keep_watching(tracking.all_routings(), 10 * time.second, stop_tracking)
	spawn engine.keep_polling(time.second * config.int_or('TRACKING_EVERY_SECONDS', 15)!,
		stop_tracking)
	// Lane Check (#58): a DM when the game of a user who turned it on starts.
	stop_lane := chan bool{}
	mut lane := commands.new_lane_checker(app, commands.new_discord_outbox(token.reveal()))
	lane_every := time.second * config.int_or('LANE_CHECK_EVERY_SECONDS', 60)!
	lane_batch := config.int_or('LANE_CHECK_BATCH', 100)!
	// Off until Riot has audited Lane Check (docs/riot-policy.md); the bot reads the same setting.
	if config.bool_or('LANE_CHECK', false)! {
		spawn keep_lane_checking(mut lane, lane_every, lane_batch, log, stop_lane)
	}
	// The statistics crawler (#54), off unless STATS_CRAWL is set.
	stop_crawl := start_crawler(db, riot_client, static_store, log, metrics)!
	stop_jobs := chan bool{}
	jobs_done := chan bool{cap: 1}
	spawn fn [mut runner, stop_jobs, jobs_done] () {
		runner.keep_running(2 * time.second, stop_jobs)
		jobs_done <- true
	}()

	reason := obs.wait_shutdown()
	// A job in progress finishes first; past 30 s its lease runs out and another worker takes it.
	stop_jobs.close()
	select {
		_ := <-jobs_done {
		}
		30 * time.second {
		}
	}
	stop_tracking.close()
	stop_crawl.close()
	stop_lane.close()
	stop_sync.close()
	stop_retention.close()
	stop_feeds.close()
	log.info('stopped', {
		'reason': json2.Any(reason)
	})
	server.close()
	db.close()
}

// keep_retention applies the retention periods now and then every `every`, until `stop` closes.
fn keep_retention(mut db store.Pg, every time.Duration, log &obs.Logger, mut metrics obs.Metrics, stop chan bool) {
	for {
		start := time.now()
		if r := store.apply_retention(mut db) {
			metrics.inc('retention_deleted_total', 'Rows deleted by the retention job', {}, r.total())
			if r.total() > 0 {
				log.info('retention applied', {
					'challenges': json2.Any(r.challenges)
					'snapshots':  json2.Any(r.snapshots)
					'matches':    json2.Any(r.matches)
					'jobs':       json2.Any(r.jobs)
					'feed_posts': json2.Any(r.feed_posts)
					'ms':         json2.Any(time.since(start).milliseconds())
				})
			}
		} else {
			log.error('retention failed', obs.err_fields(err))
		}
		select {
			_ := <-stop {
				return
			}
			every {
			}
		}
	}
}

// keep_lane_checking runs a Lane Check round every `every`, until `stop` closes.
fn keep_lane_checking(mut lane commands.LaneChecker, every time.Duration, batch int, log &obs.Logger, stop chan bool) {
	for {
		select {
			_ := <-stop {
				return
			}
			every {
			}
		}
		lane.round(batch) or { log.warn('lane check round failed', obs.err_fields(err)) }
	}
}
