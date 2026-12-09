module edge

import json2
import store
import time
import veyfert
import veyfert.discord

// SessionStore keeps each shard's gateway session in Redis so that a restart resumes instead of
// identifying again (identifies are limited per day). Sessions are keyed by the shard total:
// veyfert matches saved sessions by shard id only (veyfert#1), and resuming shard 0 of a 1-shard session
// with a total of 2 would deliver every guild twice.
@[heap]
pub struct SessionStore {
pub:
	prefix string        = 'atreus:gw'
	ttl    time.Duration = 5 * time.minute // Discord keeps a disconnected session only briefly
mut:
	kv store.Kv
}

pub fn new_session_store(kv store.Kv) &SessionStore {
	return &SessionStore{
		kv: kv
	}
}

fn (s &SessionStore) key(total int, shard int) string {
	return '${s.prefix}:session:${total}:${shard}'
}

// save stores the sessions of a bot with `total` shards, and remembers the total.
pub fn (mut s SessionStore) save(total int, sessions []veyfert.ShardSession) ! {
	for sess in sessions {
		if sess.session_id == '' {
			continue
		}
		s.kv.set(s.key(total, sess.shard), json2.encode(sess), s.ttl)!
	}
	s.kv.set('${s.prefix}:total', total.str(), s.ttl)!
}

// load returns the saved sessions of `shards` for a bot with `total` shards.
pub fn (mut s SessionStore) load(total int, shards []int) []veyfert.ShardSession {
	mut out := []veyfert.ShardSession{}
	for id in shards {
		got := s.kv.get(s.key(total, id)) or { continue }
		if !got.found {
			continue
		}
		sess := json2.decode[veyfert.ShardSession](got.value) or { continue }
		if sess.shard == id && sess.session_id != '' {
			out << sess
		}
	}
	return out
}

// saved_total is the shard total of the last saved sessions, for a process that runs every
// shard: resuming them beats identifying with a new total (resharding follows later).
pub fn (mut s SessionStore) saved_total() ?int {
	got := s.kv.get('${s.prefix}:total') or { return none }
	if !got.found || got.value.int() <= 0 {
		return none
	}
	return got.value.int()
}

// keep_saving saves the bot's sessions every `interval` until `stop` is closed, so that a crash
// loses at most `interval` of sequence numbers.
pub fn (mut s SessionStore) keep_saving(mut bot veyfert.Client, interval time.Duration, stop chan bool) {
	spawn fn [mut s, mut bot, interval, stop] () {
		for {
			select {
				_ := <-stop {
					return
				}
				interval {
					sessions := bot.sessions()
					if sessions.len > 0 {
						s.save(current_total(bot), sessions) or {}
					}
				}
			}
		}
	}()
}

// current_total is the bot's shard total now, which changes after resharding. veyfert does not
// expose it (veyfert#2), but shard_id_for(k << 22) is k % total, so the total is the first k > 0 that
// maps to shard 0.
pub fn current_total(bot &veyfert.Client) int {
	for k in 1 .. 1 << 16 {
		if bot.shard_id_for(discord.Snowflake{
			value: u64(k) << 22
		}) == 0 {
			return k
		}
	}
	return 1
}
