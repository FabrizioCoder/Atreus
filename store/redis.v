module store

import db.redis
import net.urllib
import sync
import time

// RedisStore is the production Kv, RateLimiter and gateway session store. Its connections come
// from a fixed pool, so any number of threads can use one RedisStore.
@[heap]
pub struct RedisStore {
	cfg redis.Config
mut:
	pool chan &redis.DB
	mu   &sync.Mutex = sync.new_mutex()
	shas map[string]string // script text -> SHA1 after SCRIPT LOAD
}

// parse_redis_url reads redis://[user:pass@]host:port/db, or rediss:// for TLS.
pub fn parse_redis_url(raw string) !redis.Config {
	u := urllib.parse(raw)!
	if u.scheme !in ['redis', 'rediss'] {
		return error('store: REDIS_URL must start with redis:// or rediss://')
	}
	port := u.port()
	db := u.path.trim_left('/')
	mut cfg := redis.Config{
		host:            u.hostname()
		port:            if port == '' { u16(6379) } else { u16(port.int()) }
		database:        if db == '' { 0 } else { db.int() }
		tls:             u.scheme == 'rediss'
		tls_validate:    u.scheme == 'rediss'
		connect_timeout: 3 * time.second
		read_timeout:    5 * time.second
		write_timeout:   5 * time.second
		keep_alive:      true
	}
	if user := u.user {
		if user.username != '' {
			cfg.username = user.username
		}
		cfg.password = user.password
	}
	return cfg
}

// connect_redis opens `size` connections to the server in `url`.
pub fn connect_redis(url string, size int) !&RedisStore {
	cfg := parse_redis_url(url)!
	mut s := &RedisStore{
		cfg:  cfg
		pool: chan &redis.DB{cap: size}
	}
	for _ in 0 .. size {
		s.pool <- new_conn(cfg)!
	}
	return s
}

fn (mut s RedisStore) take() !&redis.DB {
	select {
		db := <-s.pool {
			return db
		}
		5 * time.second {
			return error('store: no Redis connection free after 5 s')
		}
	}
	return error('unreachable')
}

// give returns a connection to the pool; a connection that failed is replaced by a new one.
fn (mut s RedisStore) give(db &redis.DB, failed bool) {
	if !failed {
		s.pool <- db
		return
	}
	mut old := unsafe { db }
	old.close() or {}
	fresh := new_conn(s.cfg) or {
		// Keep the broken one in the pool: its next use reconnects or fails again.
		s.pool <- db
		return
	}
	s.pool <- fresh
}

// new_conn connects and moves the connection to the heap, where the pool can share it.
fn new_conn(cfg redis.Config) !&redis.DB {
	db := redis.connect(cfg)!
	return &redis.DB{
		...db
	}
}

// cmd runs one command on a pooled connection.
pub fn (mut s RedisStore) cmd(args ...string) !redis.RedisValue {
	mut db := s.take()!
	v := db.cmd(...args) or {
		s.give(db, true)
		return err
	}
	s.give(db, false)
	return v
}

// eval runs a Lua script by its SHA, loading it the first time (and after a server restart).
pub fn (mut s RedisStore) eval(script string, keys []string, args []string) !redis.RedisValue {
	s.mu.lock()
	mut sha := s.shas[script] or { '' }
	s.mu.unlock()
	if sha == '' {
		sha = value_str(s.cmd('SCRIPT', 'LOAD', script)!)
		s.mu.lock()
		s.shas[script] = sha
		s.mu.unlock()
	}
	mut all := ['EVALSHA', sha, keys.len.str()]
	all << keys
	all << args
	return s.cmd(...all) or {
		if err.msg().contains('NOSCRIPT') {
			s.mu.lock()
			s.shas.delete(script)
			s.mu.unlock()
			return s.eval(script, keys, args)
		}
		return err
	}
}

pub fn (mut s RedisStore) close() {
	for {
		select {
			db := <-s.pool {
				mut d := unsafe { db }
				d.close() or {}
			}
			else {
				return
			}
		}
	}
}

pub fn (mut s RedisStore) ping() ! {
	s.cmd('PING')!
}

// value_str turns a reply into text; nil becomes ''.
pub fn value_str(v redis.RedisValue) string {
	return match v {
		string { v }
		[]u8 { v.bytestr() }
		i64 { v.str() }
		bool {
			if v { '1' } else { '0' }
		}
		f64 { v.str() }
		redis.RedisVerbatim { v.data.bytestr() }
		else { '' }
	}
}

pub fn value_int(v redis.RedisValue) i64 {
	return match v {
		i64 { v }
		string { v.i64() }
		[]u8 { v.bytestr().i64() }
		else { 0 }
	}
}

pub fn value_list(v redis.RedisValue) []redis.RedisValue {
	return match v {
		[]redis.RedisValue { v }
		redis.RedisSet { v.elements }
		else { [] }
	}
}

fn is_nil(v redis.RedisValue) bool {
	return v is redis.RedisNull
}

pub fn (mut s RedisStore) get(key string) !Got {
	v := s.cmd('GET', key)!
	if is_nil(v) {
		return Got{}
	}
	return Got{
		value: value_str(v)
		found: true
	}
}

pub fn (mut s RedisStore) set(key string, value string, ttl time.Duration) ! {
	if ttl > 0 {
		s.cmd('SET', key, value, 'PX', ttl.milliseconds().str())!
	} else {
		s.cmd('SET', key, value)!
	}
}

pub fn (mut s RedisStore) set_nx(key string, value string, ttl time.Duration) !bool {
	v := if ttl > 0 {
		s.cmd('SET', key, value, 'NX', 'PX', ttl.milliseconds().str())!
	} else {
		s.cmd('SET', key, value, 'NX')!
	}
	return !is_nil(v)
}

pub fn (mut s RedisStore) del(key string) ! {
	s.cmd('DEL', key)!
}

const incr_script = "local n = redis.call('INCRBY', KEYS[1], ARGV[1])
if n == tonumber(ARGV[1]) and tonumber(ARGV[2]) > 0 then redis.call('PEXPIRE', KEYS[1], ARGV[2]) end
return n"

pub fn (mut s RedisStore) incr(key string, by i64, ttl time.Duration) !i64 {
	return value_int(s.eval(incr_script, [key], [by.str(), ttl.milliseconds().str()])!)
}
