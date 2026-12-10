// load_test drives /profile through the real command path (#63): the interaction handler, the
// deferral, the Riot client with its rate limiter and cache, the renderer and the edit that
// answers. Riot is the fake server with a fixed delay, Discord the testing transport, so the
// numbers are Atreus' own. It checks them against the SLOs in docs/performance.md and exits 1
// when one is missed:
//   v -prod run tools/load_test [requests] [concurrency] [riot delay ms]
module main

import arrays
import commands
import json2
import obs
import os
import render
import riot
import riot.fake
import store
import sync
import time
import veyfert
import veyfert.testing

const fixtures = os.join_path(os.dir(os.dir(os.dir(@FILE))), 'riot', 'fake', 'fixtures')

// The SLOs this tool checks (docs/performance.md).
const slo_ack_p99 = 1000 * time.millisecond // Discord drops an interaction not answered in 3 s
const slo_cached_p95 = 1500 * time.millisecond
const slo_uncached_p95 = 3000 * time.millisecond

struct Run {
mut:
	mu     &sync.Mutex = sync.new_mutex()
	ack    []time.Duration
	answer []time.Duration
	lost   int
}

fn percentile(sorted []time.Duration, p f64) time.Duration {
	if sorted.len == 0 {
		return 0
	}
	return sorted[int(f64(sorted.len - 1) * p)]
}

fn ms(d time.Duration) string {
	return '${d.milliseconds()} ms'
}

// riot_id finds the Riot ID the fixtures recorded.
fn riot_id() !(string, string) {
	dir := os.join_path(fixtures, 'asia', 'riot', 'account', 'v1', 'accounts', 'by-riot-id')
	name := os.ls(dir)![0]
	tag := os.ls(os.join_path(dir, name))![0].all_before('.json')
	return name, tag
}

fn new_bot(server &fake.Server, keep bool) !(&veyfert.Client, &testing.Transport) {
	mut s := unsafe { server }
	kv := store.new_memory_kv()
	rc := riot.new_client(riot.HttpTransport{}, riot.new_memory_limiter([
		riot.Limit{500, 10 * time.second},
	]), kv, riot.ClientOptions{
		key:      fn () string {
			return 'RGAPI-load' // gitleaks:allow (fake)
		}
		base_url: s.base_url()
		keep:     keep
	})
	app := &commands.App{
		version:  'load'
		website:  ''
		log:      obs.memory_logger()
		metrics:  obs.new_metrics()
		kv:       kv
		riot:     rc
		renderer: render.new_renderer()!
		// Every request comes from one test server: its per-minute budget (#64) is not under test.
		limits:   commands.Limits{
			guild_per_minute: 0
		}
	}
	mut api := testing.new_transport()
	mut bot := testing.client(none, api)
	commands.install_defaults(mut bot, app)
	commands.add_all(mut bot, app)
	return bot, api
}

// one sends interaction `k` and waits for the edit that answers it, found by its token.
fn one(mut bot veyfert.Client, mut api testing.Transport, options string, k int, mut run Run) {
	payload := testing.command_interaction('profile', options, user_id: '${1000 + k}')
		.replace('"token":"token"', '"token":"load${k}"').replace('"id":"100"', '"id":"${9000 + k}"')
	start := time.now()
	bot.handle_http(payload, 3 * time.second)
	ack := time.since(start)
	needle := '/load${k}/'
	deadline := start.add(40 * time.second)
	mut answered := time.Duration(-1)
	for time.now() < deadline {
		reqs := api.requests()
		if reqs.any(it.url.contains(needle) && it.method == .patch) {
			answered = time.since(start)
			break
		}
		time.sleep(5 * time.millisecond)
	}
	run.mu.lock()
	run.ack << ack
	if answered >= 0 {
		run.answer << answered
	} else {
		run.lost++
	}
	run.mu.unlock()
}

fn phase(name string, server &fake.Server, keep bool, options string, n int, c int, slo time.Duration) !bool {
	mut bot, mut api := new_bot(server, keep)!
	if keep {
		// Fill the cache once, as a first user would.
		mut warm := &Run{}
		one(mut bot, mut api, options, 0, mut warm)
	}
	mut run := &Run{}
	start := time.now()
	mut wg := sync.new_waitgroup()
	for w in 0 .. c {
		wg.add(1)
		spawn fn [mut bot, mut api, options, n, c, w, mut run, mut wg] () {
			for k := w + 1; k <= n; k += c {
				one(mut bot, mut api, options, k, mut run)
			}
			wg.done()
		}()
	}
	wg.wait()
	took := time.since(start)
	run.ack.sort(a < b)
	run.answer.sort(a < b)
	ack99 := percentile(run.ack, 0.99)
	ans50 := percentile(run.answer, 0.5)
	ans95 := percentile(run.answer, 0.95)
	ans99 := percentile(run.answer, 0.99)
	mean := if run.answer.len > 0 {
		time.Duration((arrays.sum(run.answer.map(i64(it))) or { 0 }) / run.answer.len)
	} else {
		time.Duration(0)
	}
	rate := f64(run.answer.len) / took.seconds()
	println('${name:-9} ${run.answer.len}/${n} answered in ${took.seconds():.1f} s (${rate:.1f}/s), lost ${run.lost}')
	println('          ack p99 ${ms(ack99)} · answer mean ${ms(mean)} p50 ${ms(ans50)} p95 ${ms(ans95)} p99 ${ms(ans99)}')
	ok := run.lost == 0 && ack99 <= slo_ack_p99 && ans95 <= slo
	println('          SLO ack p99 ≤ ${ms(slo_ack_p99)}, answer p95 ≤ ${ms(slo)}: ${if ok {
		'met'
	} else {
		'MISSED'
	}}')
	return ok
}

fn main() {
	n := if os.args.len > 1 { os.args[1].int() } else { 200 }
	c := if os.args.len > 2 { os.args[2].int() } else { 8 }
	delay := if os.args.len > 3 { os.args[3].int() } else { 120 }
	mut server := fake.start(fixtures) or { panic(err) }
	defer {
		server.close()
	}
	server.slow(delay * time.millisecond)
	name, tag := riot_id() or { panic(err) }
	options := '[{"name":"riot_id","type":3,"value":${json2.encode('${name}#${tag}')}},{"name":"region","type":3,"value":"kr"}]'
	println('load_test: ${n} /profile per phase, ${c} at a time, Riot answering in ${delay} ms')
	cached := phase('cached', server, true, options, n, c, slo_cached_p95) or { panic(err) }
	uncached := phase('uncached', server, false, options, n, c, slo_uncached_p95) or { panic(err) }
	if !cached || !uncached {
		exit(1)
	}
}
