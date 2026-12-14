// Package fake: a local Riot API for tests (#21). It serves recorded fixtures from a directory
// laid out like the API, `<routing value>/<path>.json`, so `kr/lol/summoner/v4/summoners/
// by-puuid/<puuid>.json` answers `GET https://kr.api.riotgames.com/lol/summoner/v4/summoners/
// by-puuid/<puuid>`. It can also fail, slow down and rate limit on request, and it counts calls.
module fake

import compress.gzip
import net
import net.urllib
import os
import sync
import time

// Fault makes the next `times` requests whose path starts with `prefix` fail, or, with a
// `body`, answer something other than the fixture (a player who changed their icon).
pub struct Fault {
pub:
	prefix  string // '/la1/' fails a platform; '/asia/lol/match' one endpoint
	status  int    // 0 drops the connection
	times   int = 1 // -1: until cleared
	headers map[string]string
	delay   time.Duration
	body    string // replaces the error body
}

@[heap]
pub struct Server {
pub:
	dir string
mut:
	listener net.TcpListener
	mu       &sync.Mutex = sync.new_mutex()
	faults   []Fault
	calls    map[string]int
	waiting  int               // requests being answered now
	peak     int               // the most there were at the same time
	headers  map[string]string // added to every answer, such as X-Method-Rate-Limit
	delay    time.Duration
	closed   bool
	stopped  chan bool = chan bool{cap: 1}
}

// start serves `dir` on a free local port.
pub fn start(dir string) !&Server {
	if !os.is_dir(dir) {
		return error('fake riot: no fixtures at ${dir}')
	}
	mut s := &Server{
		dir:      dir
		listener: net.listen_tcp(.ip, '127.0.0.1:0')!
	}
	spawn s.accept_loop()
	return s
}

// base_url is riot.ClientOptions.base_url for this server.
pub fn (mut s Server) base_url() fn (string) string {
	a := s.listener.addr() or { panic(err) }
	root := 'http://${a}'
	return fn [root] (host string) string {
		return '${root}/${host.all_before('.')}'
	}
}

pub fn (mut s Server) fail(f Fault) {
	s.mu.lock()
	s.faults << f
	s.mu.unlock()
}

pub fn (mut s Server) clear() {
	s.mu.lock()
	s.faults = []
	s.mu.unlock()
}

// slow delays every answer.
pub fn (mut s Server) slow(d time.Duration) {
	s.mu.lock()
	s.delay = d
	s.mu.unlock()
}

pub fn (mut s Server) header(name string, value string) {
	s.mu.lock()
	s.headers[name] = value
	s.mu.unlock()
}

// calls is how many requests reached a path that starts with `prefix`.
pub fn (mut s Server) calls(prefix string) int {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	mut n := 0
	for path, c in s.calls {
		if path.starts_with(prefix) {
			n += c
		}
	}
	return n
}

// at_once is the most requests that were being answered at the same time.
pub fn (mut s Server) at_once() int {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	return s.peak
}

// close stops the server. Only the accept loop closes the listener: closed from here while
// the loop waits in accept, its descriptor could go to the next test's server, and this loop
// would then take that server's requests. So close wakes the loop with a connection and
// waits for it to stop.
pub fn (mut s Server) close() {
	s.mu.lock()
	was := s.closed
	s.closed = true
	s.mu.unlock()
	if was {
		return
	}
	addr := s.listener.addr() or {
		s.listener.close() or {}
		return
	}
	mut wake := net.dial_tcp(addr.str()) or {
		s.listener.close() or {}
		return
	}
	wake.close() or {}
	_ := <-s.stopped
}

fn (mut s Server) accept_loop() {
	for {
		mut conn := s.listener.accept() or {
			if s.is_closed() {
				s.listener.close() or {}
				s.stopped <- true
				return
			}
			continue
		}
		if s.is_closed() {
			conn.close() or {}
			s.listener.close() or {}
			s.stopped <- true
			return
		}
		spawn s.handle(mut conn)
	}
}

fn (mut s Server) is_closed() bool {
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	return s.closed
}

fn (mut s Server) handle(mut conn net.TcpConn) {
	defer {
		conn.close() or {}
	}
	conn.set_read_timeout(5 * time.second)
	mut buf := []u8{len: 8192}
	n := conn.read(mut buf) or { return }
	request := buf[..n].bytestr()
	line := request.all_before('\r\n')
	gzipped := request.to_lower().contains('accept-encoding: gzip')
	parts := line.split(' ')
	if parts.len < 2 {
		return
	}
	target := parts[1]
	path := target.all_before('?')
	s.mu.lock()
	s.calls[path]++
	s.waiting++
	if s.waiting > s.peak {
		s.peak = s.waiting
	}
	mut fault := ?Fault(none)
	for i, f in s.faults {
		if path.starts_with(f.prefix) && f.times != 0 {
			fault = f
			if f.times > 0 {
				s.faults[i] = Fault{
					...f
					times: f.times - 1
				}
			}
			break
		}
	}
	delay := s.delay
	extra := s.headers.clone()
	s.mu.unlock()
	if delay > 0 {
		time.sleep(delay)
	}
	if f := fault {
		if f.delay > 0 {
			time.sleep(f.delay)
		}
	}
	// Before the answer goes out: the client may send its next request as soon as it has it.
	s.mu.lock()
	s.waiting--
	s.mu.unlock()
	if f := fault {
		if f.status == 0 {
			return // the connection drops
		}
		mut h := extra.clone()
		for k, v in f.headers {
			h[k] = v
		}
		body := if f.body != '' {
			f.body
		} else {
			'{"status":{"message":"fake fault","status_code":${f.status}}}'
		}
		write(mut conn, f.status, h, body, gzipped)
		return
	}
	status, body := s.answer(target)
	write(mut conn, status, extra, body, gzipped)
}

// answer finds the fixture for a request. Query parameters are ignored, except `count` and
// `start` on lists of match IDs.
fn (s &Server) answer(target string) (int, string) {
	path := urllib.query_unescape(target.all_before('?')) or { target.all_before('?') }
	if path.contains('..') {
		return 400, '{"status":{"message":"bad request","status_code":400}}'
	}
	file := os.join_path(s.dir, path.trim_left('/') + '.json')
	body := os.read_file(file) or {
		return 404, '{"status":{"message":"Data not found","status_code":404}}'
	}
	if path.ends_with('/ids') {
		q := urllib.parse_query(target.all_after('?')) or { urllib.Values{} }
		first := (q.get('start') or { '0' }).int()
		count := (q.get('count') or { '20' }).int()
		ids := body.trim_space().trim('[]').split(',').map(it.trim_space()).filter(it != '')
		lo := if first < ids.len { first } else { ids.len }
		hi := if lo + count < ids.len { lo + count } else { ids.len }
		return 200, '[' + ids[lo..hi].join(',') + ']'
	}
	return 200, body
}

// write answers like Riot: compressed when the request accepts gzip.
fn write(mut conn net.TcpConn, status int, headers map[string]string, text string, gzipped bool) {
	mut body := text
	mut encoding := ''
	if gzipped {
		if packed := gzip.compress(text.bytes()) {
			body = packed.bytestr()
			encoding = 'Content-Encoding: gzip\r\n'
		}
	}
	mut h := 'HTTP/1.1 ${status} X\r\nContent-Type: application/json;charset=utf-8\r\n${encoding}Content-Length: ${body.len}\r\nConnection: close\r\n'
	for k, v in headers {
		h += '${k}: ${v}\r\n'
	}
	conn.write_string(h + '\r\n' + body) or {}
}
