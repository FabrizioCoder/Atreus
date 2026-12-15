module web

import net
import net.http
import obs
import os
import time
import viltrum.engine

const site_dir = os.join_path(os.dir(os.dir(@FILE)), 'site')

fn get(path string, headers string) !string {
	app := new_site(obs.new_metrics(), dir: site_dir)!
	return app.handle_raw('GET ${path} HTTP/1.1\r\nHost: atreus.test\r\n${headers}\r\n')!
}

fn test_pages_and_headers() ! {
	for path in ['/', '/index.html', '/commands.html', '/privacy.html', '/terms.html'] {
		r := get(path, '')!
		assert r.starts_with('HTTP/1.1 200'), path
		assert r.contains('Content-Type: text/html; charset=utf-8'), path
		assert r.contains('isn&#x27;t endorsed by Riot Games'), 'the legal notice is on ${path}'
		assert r.contains("Content-Security-Policy: default-src 'none'")
		assert r.contains('X-Content-Type-Options: nosniff') && r.contains('Referrer-Policy: ')
		assert r.contains('Cache-Control: ') && r.contains('max-age=300'), r.all_before('\r\n\r\n')
	}
}

// Every link and picture of the site that points inside it exists.
fn test_no_broken_links() ! {
	mut seen := map[string]bool{}
	for page in os.ls(site_dir)!.filter(it.ends_with('.html')) {
		html := os.read_file(os.join_path(site_dir, page))!
		for attr in ['href="', 'src="'] {
			for part in html.split(attr)[1..] {
				link := part.all_before('"')
				if link.contains(':') || link.starts_with('#') || link in seen {
					continue
				}
				seen[link] = true
				r := get('/' + link.all_before('#'), '')!
				assert r.starts_with('HTTP/1.1 200'), '${page} links to ${link}'
			}
		}
	}
	assert seen.len >= 8, seen.keys().str()
	css := os.read_file(os.join_path(site_dir, 'style.css'))!
	files := css.split("url('")[1..].map(it.all_before("'"))
	assert files.len == 5, 'the five fonts: ${files}'
	for file in files {
		r := get('/' + file, '')!
		assert r.starts_with('HTTP/1.1 200') && r.contains('Content-Type: font/woff2'), file
	}
}

// The policy has to allow what the pages load, and the pages must not need more than it allows.
fn test_pages_fit_the_policy() ! {
	for page in os.ls(site_dir)!.filter(it.ends_with('.html')) {
		html := os.read_file(os.join_path(site_dir, page))!
		for blocked in ['<script', '<iframe', '<form', ' style="', '<style', ' onclick='] {
			assert !html.contains(blocked), '${page}: the policy blocks ${blocked}'
		}
		// Nothing is loaded from another site, which would learn who visits: fonts come from here.
		for part in html.split('<link ')[1..] {
			tag := part.all_before('>')
			assert !tag.contains('href="http') && !tag.contains('href="//'), '${page}: ${tag}'
		}
		assert !html.contains('src="http'), page
	}
}

// Vercel serves the same site with the headers of deploy/vercel.json, so both must agree.
fn test_vercel_sends_the_same_headers() ! {
	config := os.read_file(os.join_path(os.dir(site_dir), 'deploy', 'vercel.json'))!
	assert config.contains('"${content_policy}"')
	answer := get('/', '')!
	for name in ['X-Content-Type-Options', 'Referrer-Policy'] {
		value := answer.find_between('${name}: ', '\r\n')
		assert value != '' && config.contains('"key": "${name}", "value": "${value}"'), name
	}
	assert config.contains('max-age=${cache_seconds}"')
}

fn test_what_is_not_served() ! {
	for path in ['/nope', '/README.md', '/readme.MD', '/../toolchain.env', '/%2e%2e/toolchain.env',
		'/..%2ftoolchain.env', '/.git/config', '/img'] {
		r := get(path, '')!
		assert !r.starts_with('HTTP/1.1 200'), path
		assert !r.contains('V_COMMIT'), path
	}
	app := new_site(obs.new_metrics(), dir: site_dir)!
	post := app.handle_raw('POST / HTTP/1.1\r\nHost: atreus.test\r\nContent-Length: 2\r\n\r\nhi')!
	assert post.starts_with('HTTP/1.1 405'), post
	if _ := new_site(obs.new_metrics(), dir: '/nowhere') {
		assert false, 'a wrong directory fails at start'
	} else {
		assert err.msg().contains('SITE_DIR')
	}
}

fn test_unchanged_files_are_not_sent_again() ! {
	first := get('/style.css', '')!
	etag := first.find_between('ETag: ', '\r\n')
	assert etag != ''
	again := get('/style.css', 'If-None-Match: ${etag}\r\n')!
	assert again.starts_with('HTTP/1.1 304'), again
}

// Over a real socket: a picture too large to be answered from memory, the counters, the stop.
fn test_serves_and_stops() ! {
	mut l := net.listen_tcp(.ip, '127.0.0.1:0')!
	addr := l.addr()!.str()
	l.close()!
	mut metrics := obs.new_metrics()
	mut stop := engine.new_stop()
	app := new_site(metrics, dir: site_dir, stop: stop)!
	done := chan string{cap: 1}
	spawn fn [app, addr, done] () {
		app.listen(addr) or {
			done <- err.msg()
			return
		}
		done <- ''
	}()
	mut r := http.Response{}
	for _ in 0 .. 50 {
		r = http.get('http://${addr}/img/leaderboard.webp') or {
			time.sleep(100 * time.millisecond)
			continue
		}
		break
	}
	assert r.status_code == 200 && (r.header.get(.content_type) or { '' }) == 'image/webp'
	assert r.body.len == os.file_size(os.join_path(site_dir, 'img', 'leaderboard.webp'))
	assert http.get('http://${addr}/nope')!.status_code == 404
	assert metrics.value('web_requests_total', {
		'status': '200'
	}) == 1
	assert metrics.value('web_requests_total', {
		'status': '404'
	}) == 1
	stop.request()
	select {
		msg := <-done {
			assert msg == '', msg
		}
		10 * time.second {
			assert false, 'listen did not return'
		}
	}
}
