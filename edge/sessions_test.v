module edge

import json2
import store
import sync
import time
import veyfert
import veyfert.rest
import veyfert.testing.ws

// MultiGateway plays Discord's gateway for several connections at once, as Discord does while a
// bot reshards: every session receives the events of the guilds its [shard, total] owns, so an
// event can reach an old and a new session at the same time.
@[heap]
struct MultiGateway {
	port   int
	guilds []u64
mut:
	mu       &sync.Mutex = sync.new_mutex()
	sessions []&FakeSession
	log      []string // "identify 0/1", "resume 0/1"
	next     int
}

@[heap]
struct FakeSession {
mut:
	id    string
	shard int
	total int
	conn  &ws.Conn = unsafe { nil }
	seq   int
	alive bool
}

struct Envelope {
	op int
	d  json2.Any
}

fn start_multi_gateway(port int, guilds []u64) !&MultiGateway {
	mut gw := &MultiGateway{
		port:   port
		guilds: guilds
	}
	ws.listen(port, fn (mut c ws.Conn) ! {
		c.write_string('{"op":10,"d":{"heartbeat_interval":1000}}')!
	}, fn [mut gw] (mut c ws.Conn, text string) ! {
		gw.answer(mut c, text)!
	})!
	return gw
}

fn (g &MultiGateway) url() string {
	return 'ws://127.0.0.1:${g.port}'
}

fn owns(gid u64, shard int, total int) bool {
	return int((gid >> 22) % u64(total)) == shard
}

fn (mut g MultiGateway) send(mut s FakeSession, name string, data string) ! {
	s.seq++
	s.conn.write_string('{"op":0,"s":${s.seq},"t":"${name}","d":${data}}')!
}

fn (mut g MultiGateway) answer(mut c ws.Conn, text string) ! {
	env := json2.decode[Envelope](text)!
	match env.op {
		1 {
			c.write_string('{"op":11}')!
		}
		2 {
			shard := env.d.as_map()['shard'] or { json2.Any([]json2.Any{}) }.as_array()
			id := shard[0].int()
			total := shard[1].int()
			g.mu.lock()
			g.next++
			mut s := &FakeSession{
				id:    's${g.next}'
				shard: id
				total: total
				conn:  &c
				alive: true
			}
			g.sessions << s
			g.log << 'identify ${id}/${total}'
			mine := g.guilds.filter(owns(it, id, total))
			ids := mine.map('{"id":"${it}","unavailable":true}').join(',')
			g.send(mut s, 'READY', '{"session_id":"${s.id}","resume_gateway_url":"${g.url()}","user":{"id":"1","username":"bot","bot":true},"application":{"id":"1"},"guilds":[${ids}]}')!
			for gid in mine {
				g.send(mut s, 'GUILD_CREATE', '{"id":"${gid}","name":"g","owner_id":"2","member_count":1,"roles":[],"members":[],"channels":[]}')!
			}
			g.mu.unlock()
		}
		6 {
			sid := (env.d.as_map()['session_id'] or { json2.Any('') }).str()
			g.mu.lock()
			for mut s in g.sessions {
				if s.id == sid {
					s.conn = &c
					s.alive = true
					g.log << 'resume ${s.shard}/${s.total}'
					g.send(mut s, 'RESUMED', '{}')!
				}
			}
			g.mu.unlock()
		}
		else {}
	}
}

// dispatch_guild sends an event of guild `gid` to every live session that owns it.
fn (mut g MultiGateway) dispatch_guild(gid u64, name string, data string) int {
	g.mu.lock()
	defer {
		g.mu.unlock()
	}
	mut sent := 0
	for mut s in g.sessions {
		if s.alive && owns(gid, s.shard, s.total) {
			g.send(mut s, name, data) or {
				s.alive = false
				continue
			}
			sent++
		}
	}
	return sent
}

fn (mut g MultiGateway) events() []string {
	g.mu.lock()
	defer {
		g.mu.unlock()
	}
	return g.log.clone()
}

// GatewayBot answers /gateway/bot with a shard count a test can change, and {} elsewhere.
@[heap]
struct GatewayBot {
mut:
	mu     &sync.Mutex = sync.new_mutex()
	url    string
	shards int
}

fn (mut t GatewayBot) set_shards(n int) {
	t.mu.lock()
	t.shards = n
	t.mu.unlock()
}

fn (mut t GatewayBot) send(req rest.HttpRequest) !rest.HttpResponse {
	if req.url.contains('/gateway/bot') {
		t.mu.lock()
		n := t.shards
		t.mu.unlock()
		return rest.HttpResponse{
			status: 200
			body:   '{"url":"${t.url}","shards":${n},"session_start_limit":{"total":1000,"remaining":1000,"reset_after":0,"max_concurrency":16}}'
		}
	}
	return rest.HttpResponse{
		status: 200
		body:   '{}'
	}
}

fn wait_until(timeout time.Duration, cond fn () bool) bool {
	deadline := time.now().add(timeout)
	for time.now() < deadline {
		if cond() {
			return true
		}
		time.sleep(20 * time.millisecond)
	}
	return false
}

fn new_fake_bot(gw &MultiGateway, api &GatewayBot, opts veyfert.ClientOptions) &veyfert.Client {
	mut bot := veyfert.new_client(veyfert.ClientOptions{
		...opts
		token:       'test-token'
		gateway_url: gw.url()
	})
	bot.rest.transport = api
	bot.logger.set_level(.disabled)
	return bot
}

fn test_restart_resumes_the_saved_sessions() ! {
	mut gw := start_multi_gateway(31881, [u64(30) << 22, u64(31) << 22])!
	mut api := &GatewayBot{
		url:    gw.url()
		shards: 2
	}
	mut sessions := new_session_store(store.new_memory_kv())
	mut first := new_fake_bot(gw, api, token: '')
	spawn fn [mut first] () {
		first.run() or {}
	}()
	assert wait_until(10 * time.second, fn [mut gw] () bool {
		return gw.events().filter(it.starts_with('identify')).len == 2
	})
	time.sleep(300 * time.millisecond)
	sessions.save(current_total(first), first.sessions())!
	first.stop()
	time.sleep(300 * time.millisecond)

	// The restart: the total and the sessions come from the store.
	total := sessions.saved_total() or { panic('no saved total') }
	assert total == 2
	saved := sessions.load(total, [0, 1])
	assert saved.len == 2
	mut second := new_fake_bot(gw, api,
		token:    ''
		shards:   veyfert.ShardRange{
			start: 0
			end:   total
			total: total
		}
		sessions: saved
	)
	spawn fn [mut second] () {
		second.run() or {}
	}()
	assert wait_until(10 * time.second, fn [mut gw] () bool {
		return gw.events().filter(it.starts_with('resume')).len == 2
	}), '${gw.events()}'
	second.stop()
	ev := gw.events()
	assert ev.filter(it.starts_with('identify')).len == 2, 'the restart identified again: ${ev}'
}

fn test_sessions_of_another_total_are_not_used() ! {
	mut s := new_session_store(store.new_memory_kv())
	s.save(1, [veyfert.ShardSession{
		shard:      0
		session_id: 'old'
		resume_url: 'ws://x'
		seq:        5
	}])!
	assert s.load(2, [0, 1]).len == 0
	assert s.load(1, [0]).len == 1
}

struct Seen {
mut:
	mu     &sync.Mutex = sync.new_mutex()
	counts map[string]int
}

// While the bot moves from 1 to 3 shards, events flow to every session that owns their guild,
// old and new, as Discord sends them. Every event must reach the bot's listeners exactly once.
fn test_resharding_loses_and_duplicates_no_events() ! {
	guilds := [u64(0) << 22, u64(1) << 22, u64(2) << 22, u64(4) << 22, u64(5) << 22]
	mut gw := start_multi_gateway(31882, guilds)!
	mut api := &GatewayBot{
		url:    gw.url()
		shards: 1
	}
	mut bot := new_fake_bot(gw, api,
		token:      ''
		resharding: veyfert.Resharding{
			interval:   time.second
			percentage: 80
		}
	)
	mut seen := &Seen{}
	bot.on_raw(fn [mut seen] (e veyfert.RawEvent, mut c veyfert.Client) ! {
		if e.name == 'TYPING_START' {
			id := e.data.all_after('"n":').all_before('}')
			seen.mu.lock()
			seen.counts[id]++
			seen.mu.unlock()
		}
	})
	spawn fn [mut bot] () {
		bot.run() or {}
	}()
	assert wait_until(10 * time.second, fn [mut gw] () bool {
		return gw.events().len >= 1
	})
	time.sleep(500 * time.millisecond)
	api.set_shards(3) // Discord now recommends 3 shards: 3000 guilds in 2500 slots
	mut sent := []string{}
	mut n := 0
	deadline := time.now().add(25 * time.second)
	mut switched := false
	mut switched_at := time.now()
	for time.now() < deadline {
		n++
		gid := guilds[n % guilds.len]
		if gw.dispatch_guild(gid, 'TYPING_START', '{"guild_id":"${gid}","channel_id":"1","user_id":"2","timestamp":0,"n":${n}}') > 0 {
			sent << n.str()
		}
		if !switched && current_total(bot) == 3 {
			switched = true
			switched_at = time.now()
		}
		if switched && time.since(switched_at) > 2 * time.second {
			break
		}
		time.sleep(5 * time.millisecond)
	}
	assert current_total(bot) == 3, 'the bot never resharded: ${gw.events()}'
	time.sleep(500 * time.millisecond)
	bot.stop()
	seen.mu.lock()
	counts := seen.counts.clone()
	seen.mu.unlock()
	lost := sent.filter(it !in counts)
	dup := sent.filter((counts[it] or { 0 }) > 1)
	assert lost.len == 0, 'lost ${lost.len} of ${sent.len} events: ${lost}'
	assert dup.len == 0, 'duplicated ${dup.len} of ${sent.len} events: ${dup}'
	assert sent.len > 100
}
