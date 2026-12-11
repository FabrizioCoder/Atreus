module riot

import net.http
import time

// Response is what a transport got back. Header names are lowercase.
pub struct Response {
pub:
	status  int
	headers map[string]string
	body    string
}

// Transport sends GET requests. The real one is HTTPS; tests use a fake server (#21) through
// the real one, or a function.
pub interface Transport {
mut:
	get(url string, headers map[string]string, timeout time.Duration) !Response
}

pub struct HttpTransport {}

pub fn (mut t HttpTransport) get(url string, headers map[string]string, timeout time.Duration) !Response {
	mut h := http.new_header()
	for k, v in headers {
		h.add_custom(k, v)!
	}
	// Matches and timelines shrink about ten times; net.http decodes the answer.
	h.add(.accept_encoding, 'gzip')
	resp := http.fetch(
		url:          url
		method:       .get
		header:       h
		read_timeout: timeout
		user_agent:   'atreus (+https://github.com/FabrizioCoder/Atreus)'
	)!
	mut out := map[string]string{}
	for key in resp.header.keys() {
		out[key.to_lower()] = resp.header.get_custom(key) or { '' }
	}
	return Response{
		status:  resp.status_code
		headers: out
		body:    resp.body
	}
}

// FuncTransport turns a function into a transport, for unit tests.
pub struct FuncTransport {
pub:
	f fn (url string, headers map[string]string) !Response @[required]
}

pub fn (mut t FuncTransport) get(url string, headers map[string]string, timeout time.Duration) !Response {
	return t.f(url, headers)
}
