module obs

import net
import strings
import sync
import time

// Check reports whether one part of the process is healthy, with a short detail.
pub type Check = fn () (bool, string)

// Server serves /metrics, /healthz (the process is alive), /readyz (every readiness check
// passes) and extra JSON pages such as /health/shards. It speaks just enough HTTP/1.1 for
// Prometheus, Docker and Kubernetes probes.
@[heap]
pub struct Server {
mut:
	mu       &sync.Mutex = sync.new_mutex()
	metrics  &Metrics
	checks   map[string]Check
	pages    map[string]fn () string
	listener &net.TcpListener = unsafe { nil }
	closed   bool
}

pub fn new_server(metrics &Metrics) &Server {
	return &Server{
		metrics: metrics
	}
}

// ready adds a readiness check.
pub fn (mut s Server) ready(name string, check Check) {
	s.mu.lock()
	s.checks[name] = check
	s.mu.unlock()
}

// page adds a JSON page at `path`.
pub fn (mut s Server) page(path string, render fn () string) {
	s.mu.lock()
	s.pages[path] = render
	s.mu.unlock()
}

// listen binds `addr` (such as 127.0.0.1:9090 or :9090) and serves on a thread.
pub fn (mut s Server) listen(addr string) ! {
	s.listener = net.listen_tcp(.ip, addr)!
	spawn s.accept_loop()
}

pub fn (mut s Server) addr() string {
	a := s.listener.addr() or { return '' }
	return a.str()
}

pub fn (mut s Server) close() {
	s.mu.lock()
	s.closed = true
	s.mu.unlock()
	s.listener.close() or {}
}

fn (mut s Server) accept_loop() {
	for {
		mut conn := s.listener.accept() or {
			s.mu.lock()
			closed := s.closed
			s.mu.unlock()
			if closed {
				return
			}
			continue
		}
		spawn s.handle(mut conn)
	}
}

fn (mut s Server) handle(mut conn net.TcpConn) {
	defer {
		conn.close() or {}
	}
	conn.set_read_timeout(5 * time.second)
	conn.set_write_timeout(5 * time.second)
	mut buf := []u8{len: 4096}
	n := conn.read(mut buf) or { return }
	head := buf[..n].bytestr()
	line := head.all_before('\r\n')
	parts := line.split(' ')
	if parts.len < 2 || parts[0] != 'GET' {
		write_response(mut conn, 405, 'text/plain', 'method not allowed\n')
		return
	}
	path := parts[1].all_before('?')
	status, ctype, body := s.route(path)
	write_response(mut conn, status, ctype, body)
}

fn (mut s Server) route(path string) (int, string, string) {
	match path {
		'/metrics' {
			return 200, 'text/plain; version=0.0.4', s.metrics.expose()
		}
		'/healthz' {
			return 200, 'text/plain', 'ok\n'
		}
		'/readyz' {
			s.mu.lock()
			checks := s.checks.clone()
			s.mu.unlock()
			mut ok := true
			mut sb := strings.new_builder(256)
			mut names := checks.keys()
			names.sort()
			for name in names {
				good, detail := checks[name]()
				ok = ok && good
				sb.writeln('${if good { 'ok  ' } else { 'FAIL' }} ${name}: ${detail}')
			}
			return if ok { 200 } else { 503 }, 'text/plain', sb.str()
		}
		else {
			s.mu.lock()
			render := s.pages[path] or {
				s.mu.unlock()
				return 404, 'text/plain', 'not found\n'
			}
			s.mu.unlock()
			return 200, 'application/json', render()
		}
	}
}

fn write_response(mut conn net.TcpConn, status int, ctype string, body string) {
	reason := match status {
		200 { 'OK' }
		404 { 'Not Found' }
		405 { 'Method Not Allowed' }
		else { 'Service Unavailable' }
	}
	conn.write_string('HTTP/1.1 ${status} ${reason}\r\nContent-Type: ${ctype}\r\nContent-Length: ${body.len}\r\nConnection: close\r\n\r\n${body}') or {}
}
