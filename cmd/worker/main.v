// worker runs background work: tracking, the match crawler, the Data Dragon sync and scheduled
// posts. Configuration comes from the environment (see .env.example).
module main

import config
import json2
import obs
import render
import staticdata
import store
import time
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
	mut metrics := obs.new_metrics()
	mut db := store.pg_from_env()!
	store.migrate_on_start(mut db, log)!
	mut server := obs.new_server(metrics)
	server.ready('postgres', fn [mut db] () (bool, string) {
		db.ping() or { return false, config.redact(err.msg()) }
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

	reason := obs.wait_shutdown()
	stop_sync.close()
	stop_retention.close()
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
