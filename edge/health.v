module edge

import json2
import obs
import sync
import time
import veyfert

pub enum ShardState {
	connecting
	ready
	disconnected
}

// ShardStatus is the health of one shard as /health/shards reports it.
pub struct ShardStatus {
pub mut:
	id              int
	state           ShardState
	since           time.Time
	guilds          int
	rtt_ms          int = -1 // heartbeat round trip; -1 before the first acknowledgement
	last_event      time.Time
	disconnects     int
	last_close_code int
}

// ShardHealth follows every shard of this process through veyfert's lifecycle events and
// reads each shard's heartbeat round trip from veyfert (`shard_latency`).
@[heap]
pub struct ShardHealth {
mut:
	mu      &sync.Mutex = sync.new_mutex()
	shards  map[int]ShardStatus
	metrics &obs.Metrics
}

pub fn new_shard_health(ids []int, metrics &obs.Metrics) &ShardHealth {
	mut h := &ShardHealth{
		metrics: metrics
	}
	for id in ids {
		h.shards[id] = ShardStatus{
			id:    id
			since: time.now()
		}
	}
	return h
}

// attach registers the listeners that keep the health current.
pub fn (mut h ShardHealth) attach(mut bot veyfert.Client) {
	bot.on[veyfert.GuildsReady](fn [mut h] (e veyfert.GuildsReady, mut c veyfert.Client) ! {
		h.set_state(e.shard, .ready, 0)
		h.set_guilds(e.shard, e.guilds)
	})
	bot.on[veyfert.ShardDisconnect](fn [mut h] (e veyfert.ShardDisconnect, mut c veyfert.Client) ! {
		h.set_state(e.shard, .disconnected, e.code)
	})
	bot.on[veyfert.ShardReconnect](fn [mut h] (e veyfert.ShardReconnect, mut c veyfert.Client) ! {
		h.set_state(e.shard, .ready, 0)
	})
	bot.on_raw(fn [mut h] (e veyfert.RawEvent, mut c veyfert.Client) ! {
		h.saw_event(e.shard)
	})
}

// probe reads every shard's heartbeat round trip from a thread, every `interval`, and
// publishes the latency gauges.
pub fn (mut h ShardHealth) probe(mut bot veyfert.Client, interval time.Duration) {
	spawn fn [mut h, mut bot, interval] () {
		for {
			time.sleep(interval)
			h.read_latency(bot)
		}
	}()
}

// read_latency stores each shard's last heartbeat round trip; a shard with no acknowledgement
// yet keeps -1.
fn (mut h ShardHealth) read_latency(bot &veyfert.Client) {
	h.mu.lock()
	ids := h.shards.keys()
	h.mu.unlock()
	mut m := h.metrics
	for id in ids {
		lat := bot.shard_latency(id) or { continue }
		if lat <= 0 {
			continue
		}
		h.mu.lock()
		if mut s := h.shards[id] {
			s.rtt_ms = int(lat.milliseconds())
			h.shards[id] = s
		}
		h.mu.unlock()
		m.set('shard_gateway_rtt_seconds', 'Heartbeat round trip of the shard', {
			'shard': id.str()
		}, f64(lat.microseconds()) / 1e6)
	}
	m.set('gateway_heartbeat_latency_seconds', 'Mean heartbeat round trip of this process',
		{}, f64(bot.latency().microseconds()) / 1e6)
}

fn (mut h ShardHealth) set_state(id int, state ShardState, code int) {
	h.mu.lock()
	mut s := h.shards[id] or {
		ShardStatus{
			id: id
		}
	}
	if s.state != state {
		s.since = time.now()
	}
	s.state = state
	if state == .disconnected {
		s.disconnects++
		s.last_close_code = code
	}
	h.shards[id] = s
	h.mu.unlock()
	mut m := h.metrics
	m.set('shard_up', 'Whether the shard is connected and ready', {
		'shard': id.str()
	}, if state == .ready { 1 } else { 0 })
	if state == .disconnected {
		m.inc('shard_disconnects_total', 'Gateway disconnects', {
			'shard': id.str()
			'code':  code.str()
		}, 1)
	}
}

fn (mut h ShardHealth) set_guilds(id int, guilds int) {
	h.mu.lock()
	if mut s := h.shards[id] {
		s.guilds = guilds
		h.shards[id] = s
	}
	h.mu.unlock()
	mut m := h.metrics
	m.set('shard_guilds', 'Guilds on the shard', {
		'shard': id.str()
	}, guilds)
}

fn (mut h ShardHealth) saw_event(shard int) {
	if shard < 0 {
		return // veyfert's own events (BOT_READY…) carry no shard
	}
	now := time.now()
	h.mu.lock()
	mut s := h.shards[shard] or {
		ShardStatus{
			id:    shard
			since: now
		}
	}
	s.last_event = now
	h.shards[shard] = s
	h.mu.unlock()
}

// snapshot returns every shard's status, ordered by id.
pub fn (mut h ShardHealth) snapshot() []ShardStatus {
	h.mu.lock()
	mut out := h.shards.values()
	h.mu.unlock()
	out.sort(a.id < b.id)
	return out
}

// ready is the readiness check: every shard of the process is ready.
pub fn (mut h ShardHealth) ready() (bool, string) {
	shards := h.snapshot()
	if shards.len == 0 {
		return false, 'no shards yet'
	}
	down := shards.filter(it.state != .ready).map(it.id)
	if down.len > 0 {
		return false, 'not ready: shards ${down}'
	}
	return true, '${shards.len} shards ready'
}

// json renders the /health/shards page.
pub fn (mut h ShardHealth) json() string {
	now := time.now()
	mut arr := []json2.Any{}
	for s in h.snapshot() {
		arr << json2.Any({
			'shard':            json2.Any(s.id)
			'state':            json2.Any(s.state.str())
			'since':            json2.Any(s.since.format_rfc3339())
			'guilds':           json2.Any(s.guilds)
			'rtt_ms':           json2.Any(s.rtt_ms)
			'last_event_age_s': json2.Any(if s.last_event.unix() == 0 {
				-1
			} else {
				int((now - s.last_event).seconds())
			})
			'disconnects':      json2.Any(s.disconnects)
			'last_close_code':  json2.Any(s.last_close_code)
		})
	}
	return json2.encode(arr)
}
