module edge

import json2
import obs
import sync
import time
import veyfert
import veyfert.discord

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
	rtt_ms          int = -1 // gateway round trip of the last probe; -1 before the first answer
	last_event      time.Time
	disconnects     int
	last_close_code int
}

// ShardHealth follows every shard of this process through veyfert's lifecycle events and
// measures a per-shard gateway round trip: it asks for one guild's soundboard sounds (op 31),
// which Discord answers on the same shard. veyfert only exposes the heartbeat latency averaged
// over the process (veyfert#2), so this probe is the per-shard latency.
@[heap]
pub struct ShardHealth {
mut:
	mu         &sync.Mutex = sync.new_mutex()
	shards     map[int]ShardStatus
	probe_from map[int]u64 // a guild on each shard
	probe_sent map[int]time.Time
	metrics    &obs.Metrics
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
	bot.on[veyfert.RawGuildCreate](fn [mut h] (e veyfert.RawGuildCreate, mut c veyfert.Client) ! {
		h.remember_guild(c.shard_id_for(e.id), e.id.value)
	})
	bot.on[discord.GuildCreate](fn [mut h] (e discord.GuildCreate, mut c veyfert.Client) ! {
		h.remember_guild(c.shard_id_for(e.id), e.id.value)
	})
	bot.on_raw(fn [mut h] (e veyfert.RawEvent, mut c veyfert.Client) ! {
		h.saw_event(e.shard, e.name)
	})
}

// probe sends one soundboard request per shard that has a guild, from a thread, every
// `interval`, and publishes the gateway latency gauge.
pub fn (mut h ShardHealth) probe(mut bot veyfert.Client, interval time.Duration) {
	spawn fn [mut h, mut bot, interval] () {
		for {
			time.sleep(interval)
			h.mu.lock()
			targets := h.probe_from.clone()
			h.mu.unlock()
			for shard, gid in targets {
				h.mu.lock()
				h.probe_sent[shard] = time.now()
				h.mu.unlock()
				bot.request_soundboard_sounds([discord.Snowflake{
					value: gid
				}]) or {}
			}
			mut m := h.metrics
			m.set('gateway_heartbeat_latency_seconds', 'Mean heartbeat round trip of this process',
				{}, f64(bot.latency().microseconds()) / 1e6)
		}
	}()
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

fn (mut h ShardHealth) remember_guild(shard int, gid u64) {
	h.mu.lock()
	if shard !in h.probe_from {
		h.probe_from[shard] = gid
	}
	h.mu.unlock()
}

fn (mut h ShardHealth) saw_event(shard int, name string) {
	if shard < 0 {
		return // veyfert's own events (BOT_READY…) carry no shard
	}
	now := time.now()
	mut rtt := -1
	h.mu.lock()
	mut s := h.shards[shard] or {
		ShardStatus{
			id:    shard
			since: now
		}
	}
	s.last_event = now
	if name == 'SOUNDBOARD_SOUNDS' {
		if sent := h.probe_sent[shard] {
			rtt = int((now - sent).milliseconds())
			s.rtt_ms = rtt
			h.probe_sent.delete(shard)
		}
	}
	h.shards[shard] = s
	h.mu.unlock()
	if rtt >= 0 {
		mut m := h.metrics
		m.set('shard_gateway_rtt_seconds', 'Gateway round trip of the last probe', {
			'shard': shard.str()
		}, f64(rtt) / 1000)
	}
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
