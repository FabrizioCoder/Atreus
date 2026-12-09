module edge

import obs
import os
import store
import time
import veyfert
import veyfert.cache
import veyfert.discord
import veyfert.testing

fn redis_or_skip() ?&store.RedisStore {
	url := os.getenv('ATREUS_TEST_REDIS_URL')
	if url == '' {
		eprintln('skipped: ATREUS_TEST_REDIS_URL is not set')
		return none
	}
	return store.connect_redis(url, 4) or { panic(err) }
}

fn test_redis_adapter_passes_veyferts_conformance_suite() ! {
	mut r := redis_or_skip() or { return }
	mut a := &RedisCacheAdapter{
		prefix: 'atreus-test-${os.getpid()}:dc:'
		r:      r
		log:    obs.memory_logger()
	}
	cache.check_adapter(mut a)!
	a.flush()
}

fn test_glob_escape() {
	assert glob_escape('guild:3*') == 'guild:3\\*'
	assert glob_escape('a[b]?') == 'a\\[b\\]\\?'
}

// Two bot processes share the cache through Redis: what one learns from its gateway, the other
// reads without having seen the event.
fn test_two_processes_read_a_consistent_cache() ! {
	mut r := redis_or_skip() or { return }
	prefix := 'atreus-test-${os.getpid()}:shared:'
	mut gw := testing.start_gateway(31891, ['30'])!
	mut writer := veyfert.new_client(
		token:       'test-token'
		gateway_url: gw.url()
		shards:      veyfert.ShardRange{
			start: 0
			end:   1
			total: 1
		}
		cache:       cache_options(cache.Adapter(&RedisCacheAdapter{
			prefix: prefix
			r:      r
			log:    obs.memory_logger()
		}))
	)
	writer.rest.transport = testing.new_transport()
	writer.logger.set_level(.disabled)
	spawn fn [mut writer] () {
		writer.run() or {}
	}()
	assert gw.wait_identified(5 * time.second)
	time.sleep(300 * time.millisecond)

	// The reader never connects: everything it knows comes through the adapter.
	mut reader := veyfert.new_client(
		token: 'test-token'
		cache: cache_options(cache.Adapter(&RedisCacheAdapter{
			prefix: prefix
			r:      r
			log:    obs.memory_logger()
		}))
	)
	gid := discord.Snowflake.parse('30')!
	g := reader.cache.guild(gid) or { panic('the reader does not see the guild') }
	assert g.name == 'Guild 30'
	assert reader.cache.channels(gid).len == 1
	assert reader.cache.roles(gid).len == 1

	// An update seen by the writer reaches the reader.
	gw.dispatch('CHANNEL_CREATE', '{"id":"301","type":0,"guild_id":"30","name":"alerts"}')!
	time.sleep(300 * time.millisecond)
	assert reader.cache.channels(gid).len == 2
	writer.stop()
	mut a := &RedisCacheAdapter{
		prefix: prefix
		r:      r
		log:    obs.memory_logger()
	}
	a.flush()
}
