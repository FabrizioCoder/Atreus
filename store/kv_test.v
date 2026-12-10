module store

import os
import time

// kv_contract runs the same checks on every Kv implementation.
fn kv_contract(mut kv Kv, prefix string) ! {
	k := '${prefix}:k'
	kv.del(k)!
	assert !kv.get(k)!.found
	kv.set(k, 'v1', 0)!
	g := kv.get(k)!
	assert g.found && g.value == 'v1'
	assert !kv.set_nx(k, 'v2', time.second)!
	kv.del(k)!
	assert kv.set_nx(k, 'v2', 200 * time.millisecond)!
	assert kv.get(k)!.value == 'v2'
	time.sleep(400 * time.millisecond)
	assert !kv.get(k)!.found, 'TTL must expire the key'
	c := '${prefix}:counter'
	kv.del(c)!
	assert kv.incr(c, 2, time.second)! == 2
	assert kv.incr(c, 3, time.second)! == 5
	kv.del(c)!
	// Values with spaces, quotes and unicode survive.
	kv.set(k, 'a "b" ñ\n', time.second)!
	assert kv.get(k)!.value == 'a "b" ñ\n'
	// Binary values (rendered PNGs) survive byte for byte, NUL and \r\n included.
	mut bin := []u8{len: 256, init: u8(index)}
	bin << '\r\n$5\r\n'.bytes()
	kv.set(k, bin.bytestr(), time.second)!
	assert kv.get(k)!.value.bytes() == bin
	kv.del(k)!
}

fn test_memory_kv() ! {
	mut kv := new_memory_kv()
	kv_contract(mut kv, 'mem')!
}

// test_redis_kv runs against a real server when ATREUS_TEST_REDIS_URL is set (CI, compose).
fn test_redis_kv() ! {
	url := os.getenv('ATREUS_TEST_REDIS_URL')
	if url == '' {
		eprintln('skipped: ATREUS_TEST_REDIS_URL is not set')
		return
	}
	mut r := connect_redis(url, 2)!
	defer {
		r.close()
	}
	kv_contract(mut r, 'atreus-test-${os.getpid()}')!
}

fn test_parse_redis_url() ! {
	c := parse_redis_url('rediss://user:pw@cache.example:6380/2')!
	assert c.host == 'cache.example' && c.port == 6380 && c.database == 2
	assert c.tls && c.username == 'user' && c.password == 'pw'
	d := parse_redis_url('redis://127.0.0.1')!
	assert d.port == 6379 && d.database == 0 && !d.tls
	if _ := parse_redis_url('http://x') {
		assert false
	}
}
