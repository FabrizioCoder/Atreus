// worker runs background work: tracking, the match crawler, the Data Dragon sync and scheduled
// posts. Configuration comes from the environment (see .env.example).
module main

import config
import json2
import obs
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
	mut server := obs.new_server(metrics)
	health_addr := config.get_or('HEALTH_ADDR', '127.0.0.1:9101')
	server.listen(health_addr)!
	log.info('starting', {
		'version': json2.Any(manifest.version)
		'health':  json2.Any(health_addr)
	})
	reason := obs.wait_shutdown()
	log.info('stopped', {
		'reason': json2.Any(reason)
	})
	server.close()
}
