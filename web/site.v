// Package web: Atreus's website, served by viltrum, the web framework in V's standard library.
// For now it is the static product site (site/, #67); pages made from data (#71) go here too.
module web

import obs
import os
import viltrum
import viltrum.engine
import viltrum.http1

// The site has no scripts, forms or frames, and only its fonts come from elsewhere.
const content_policy = "default-src 'none'; img-src 'self'; style-src 'self' https://fonts.googleapis.com; font-src https://fonts.gstatic.com; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"

// cache_seconds is how long a browser or a proxy keeps a file before asking again.
const cache_seconds = 300

@[params]
pub struct Options {
pub:
	dir     string       = 'site'
	workers int          = 1            // event loops; a static site needs no more
	stop    &engine.Stop = unsafe { nil } // ends listen without a signal, for tests
}

// new_site is the app, ready to listen. A panic in V ends the process, so it runs apart from the
// bot, behind a proxy that speaks HTTPS.
pub fn new_site(metrics &obs.Metrics, o Options) !&viltrum.App {
	if !has_site(o.dir) {
		return error('web: no index.html in `${o.dir}`; set SITE_DIR')
	}
	mut app := viltrum.new()
	app.server_options(viltrum.Options{
		workers:   o.workers
		max_conns: 10_000
		stop:      o.stop
		limits:    http1.Limits{
			max_body_bytes: 16 * 1024 // nothing here reads a body
			max_headers:    64        // a browser's, and those proxies add
		}
	})
	app.use(count_requests(metrics))
	app.use(viltrum.recover)
	app.use(safe_headers)
	app.use(hide_notes)
	app.static_files('/', o.dir, max_age: cache_seconds, precompressed: true)
	return app
}

// has_site: the directory holds the site, so a wrong SITE_DIR fails at start and not per visit.
pub fn has_site(dir string) bool {
	return os.is_file(os.join_path(dir, 'index.html'))
}

// count_requests counts answers by status. There is no access log: nothing about who visits is
// written down.
fn count_requests(metrics &obs.Metrics) viltrum.Handler {
	return fn [metrics] (mut c viltrum.Ctx) {
		c.next()
		mut m := unsafe { metrics }
		m.inc('web_requests_total', 'Requests answered by the website', {
			'status': c.status.str()
		}, 1)
	}
}

// safe_headers are set before the answer, so errors carry them too. HTTPS is the proxy's, and so
// is Strict-Transport-Security.
fn safe_headers(mut c viltrum.Ctx) {
	c.set_header('Content-Security-Policy', content_policy)
	c.set_header('X-Content-Type-Options', 'nosniff')
	c.set_header('Referrer-Policy', 'strict-origin-when-cross-origin')
	c.next()
}

// hide_notes keeps site/README.md, written for whoever edits the site, off the website.
fn hide_notes(mut c viltrum.Ctx) {
	if c.path().to_lower().ends_with('.md') {
		c.text(404, 'not found')
		return
	}
	c.next()
}
