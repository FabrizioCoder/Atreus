// web serves Atreus's website (site/) with viltrum. It needs no secrets, no database and no way
// out to the internet. Configuration comes from the environment (docs/configuration.md).
module main

import config
import json2
import obs
import v.vmod
import web

const manifest = vmod.decode(@VMOD_FILE) or { vmod.Manifest{} }

fn main() {
	run() or {
		eprintln('web: ${config.redact(err.msg())}')
		exit(1)
	}
}

fn run() ! {
	config.load_dotenv('.env')
	log := obs.new_logger(obs.parse_level(config.get_or('LOG_LEVEL', 'info'))).with({
		'service': json2.Any('web')
	})
	dir := config.get_or('SITE_DIR', 'site')
	mut metrics := obs.new_metrics()
	app := web.new_site(metrics, dir: dir, workers: config.int_or('WEB_WORKERS', 1)!)!
	mut server := obs.new_server(metrics)
	server.ready('site', fn [dir] () (bool, string) {
		return web.has_site(dir), dir
	})
	health_addr := config.get_or('HEALTH_ADDR', '127.0.0.1:9102')
	server.listen(health_addr)!
	addr := config.get_or('WEB_ADDR', '127.0.0.1:8080')
	log.info('starting', {
		'version': json2.Any(manifest.version)
		'addr':    json2.Any(addr)
		'health':  json2.Any(health_addr)
	})
	// viltrum traps SIGINT and SIGTERM, and returns once the open connections are closed.
	app.listen(addr)!
	log.info('stopped', map[string]json2.Any{})
	server.close()
}
