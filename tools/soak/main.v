// soak runs a group of gateway shards against Discord for a long time under synthetic load and
// writes one JSON line per lifecycle event and one per minute of stats. It exists for the wss/TLS
// stability spike (#7); docs/spikes/0001-wss-tls-stability.md has the method and the results.
module main

import os
import sync
import time
import x.json2
import veyfert
import veyfert.discord

struct Recorder {
mut:
	mu          &sync.Mutex = sync.new_mutex()
	out         os.File
	label       string
	events      map[string]int
	disconnects int
	resumes     int
	identifies  int
	load_errors int
}

fn (mut r Recorder) line(kind string, fields map[string]json2.Any) {
	mut m := fields.clone()
	m['ts'] = json2.Any(time.utc().format_rfc3339())
	m['label'] = json2.Any(r.label)
	m['kind'] = json2.Any(kind)
	text := json2.encode(m)
	r.mu.lock()
	r.out.writeln(text) or {}
	r.out.flush()
	r.mu.unlock()
}

fn (mut r Recorder) count(name string) {
	r.mu.lock()
	r.events[name]++
	r.mu.unlock()
}

fn rss_kib() int {
	status := os.read_file('/proc/self/status') or { return -1 }
	for l in status.split_into_lines() {
		if l.starts_with('VmRSS:') {
			return l.all_after(':').trim_space().all_before(' ').int()
		}
	}
	return -1
}

fn env_int(name string, default int) int {
	v := os.getenv(name)
	return if v == '' { default } else { v.int() }
}

fn main() {
	mut rec := &Recorder{
		out:   os.open_append(os.getenv_opt('SOAK_OUT') or { 'soak.jsonl' })!
		label: os.getenv_opt('SOAK_LABEL') or { 'soak' }
	}
	start := env_int('SOAK_START', 0)
	end := env_int('SOAK_END', 1)
	total := env_int('SOAK_TOTAL', 1)
	gateway_url := os.getenv('SOAK_GATEWAY_URL')
	presence_every := env_int('SOAK_PRESENCE_SECONDS', 10)
	load_every_ms := env_int('SOAK_LOAD_MS', 3000)
	channel := os.getenv('SOAK_CHANNEL')
	guild := os.getenv('DISCORD_TEST_GUILD_ID')

	mut bot := veyfert.new_client(
		token:       os.getenv('DISCORD_TOKEN')
		intents:     .guilds | .guild_messages | .guild_message_typing
		shards:      veyfert.ShardRange{
			start: start
			end:   end
			total: total
		}
		gateway_url: gateway_url
		resharding:  veyfert.Resharding{
			interval: 0
		}
	)
	rec.line('start', {
		'start':   json2.Any(start)
		'end':     json2.Any(end)
		'total':   json2.Any(total)
		'gateway': json2.Any(if gateway_url == '' { 'discord' } else { gateway_url })
	})
	bot.on_raw(fn [mut rec] (e veyfert.RawEvent, mut c veyfert.Client) ! {
		rec.count(e.name)
	})
	bot.on[veyfert.GuildsReady](fn [mut rec] (e veyfert.GuildsReady, mut c veyfert.Client) ! {
		rec.mu.lock()
		rec.identifies++
		rec.mu.unlock()
		rec.line('guilds_ready', {
			'shard':  json2.Any(e.shard)
			'guilds': json2.Any(e.guilds)
		})
	})
	bot.on[veyfert.ShardDisconnect](fn [mut rec] (e veyfert.ShardDisconnect, mut c veyfert.Client) ! {
		rec.mu.lock()
		rec.disconnects++
		rec.mu.unlock()
		rec.line('disconnect', {
			'shard':     json2.Any(e.shard)
			'code':      json2.Any(e.code)
			'reason':    json2.Any(e.reason)
			'resumable': json2.Any(e.resumable)
		})
	})
	bot.on[veyfert.ShardReconnect](fn [mut rec] (e veyfert.ShardReconnect, mut c veyfert.Client) ! {
		if e.resumed {
			rec.mu.lock()
			rec.resumes++
			rec.mu.unlock()
		}
		rec.line('reconnect', {
			'shard':   json2.Any(e.shard)
			'resumed': json2.Any(e.resumed)
		})
	})
	bot.on[veyfert.BotReady](fn [mut rec, presence_every, load_every_ms, channel, guild] (e veyfert.BotReady, mut c veyfert.Client) ! {
		rec.line('bot_ready', {
			'shards': json2.Any(e.shards)
		})
		// Writes on every shard of this process while the reader threads are blocked in reads.
		spawn fn [mut c, mut rec, presence_every] () {
			mut n := 0
			for {
				time.sleep(presence_every * time.second)
				n++
				c.set_presence(discord.Presence{
					activities: [discord.Activity{
						name:  'custom'
						kind:  .custom
						state: 'soak ${n}'
					}]
				}) or {
					rec.line('load_error', {
						'what': json2.Any('presence')
						'err':  json2.Any(err.msg())
					})
				}
			}
		}()
		if channel == '' || guild == '' {
			return
		}
		gid := discord.Snowflake.parse(guild)!
		if c.shard_id_for(gid) < 0 {
			return
		}
		cid := discord.Snowflake.parse(channel)!
		// Read load on the guild's shard: MESSAGE_CREATE, MESSAGE_DELETE and TYPING_START.
		spawn fn [mut c, mut rec, cid, gid, load_every_ms] () {
			mut n := 0
			for {
				time.sleep(load_every_ms * time.millisecond)
				n++
				msg := c.messages.write(cid, content: 'soak ${n}') or {
					rec.line('load_error', {
						'what': json2.Any('write')
						'err':  json2.Any(err.msg())
					})
					continue
				}
				c.messages.delete(cid, msg.id, '') or {}
				if n % 3 == 0 {
					c.channels.typing(cid) or {}
				}
				if n % 2 == 0 {
					c.request_soundboard_sounds([gid]) or {}
				}
			}
		}()
	})
	// One stats line a minute.
	spawn fn [mut bot, mut rec] () {
		for {
			time.sleep(time.minute)
			rec.mu.lock()
			mut ev := map[string]json2.Any{}
			for k, v in rec.events {
				ev[k] = json2.Any(v)
			}
			disconnects := rec.disconnects
			resumes := rec.resumes
			rec.mu.unlock()
			rec.line('stats', {
				'latency_ms':  json2.Any(bot.latency().milliseconds())
				'rss_kib':     json2.Any(rss_kib())
				'disconnects': json2.Any(disconnects)
				'resumes':     json2.Any(resumes)
				'events':      json2.Any(ev)
			})
		}
	}()
	bot.run() or {
		rec.line('fatal', {
			'err': json2.Any(err.msg())
		})
		exit(2)
	}
	rec.line('stopped', {})
}
