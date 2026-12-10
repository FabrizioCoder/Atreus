module riot

import time

// ErrorKind is what went wrong with a Riot call, decided from the HTTP status alone: Riot's error
// bodies are not always JSON and their text is not a contract (#16).
pub enum ErrorKind {
	bad_request  // 400: a bug in how we call Riot
	unauthorized // 401: the key is missing or malformed
	forbidden    // 403: the key is invalid, expired or revoked
	not_found    // 404: no such player, match or game
	rate_limited // 429 after our own waiting: give up for now
	unavailable  // 5xx, timeouts, network errors, or the region's breaker is open
}

// RiotError is the error every call returns. Its text never includes the key or the response
// body.
pub struct RiotError {
	Error
pub:
	kind        ErrorKind
	status      int // 0 when no response arrived
	region      string
	method      string // the endpoint, such as 'match-v5.match'
	retry_after time.Duration
	detail      string // a network error message, for logs
}

pub fn (e RiotError) msg() string {
	mut s := 'riot ${e.method} on ${e.region}: ${e.kind}'
	if e.status > 0 {
		s += ' (HTTP ${e.status})'
	}
	if e.detail != '' {
		s += ': ${e.detail}'
	}
	return s
}

pub fn (e RiotError) code() int {
	return e.status
}

// kind_of maps an HTTP status to an ErrorKind; none for success.
pub fn kind_of(status int) ?ErrorKind {
	return match status {
		200...299 { none }
		400 { .bad_request }
		401 { .unauthorized }
		403 { .forbidden }
		404 { .not_found }
		429 { .rate_limited }
		else {
			if status >= 500 { ErrorKind.unavailable } else { ErrorKind.bad_request }
		}
	}
}

// is_not_found reports whether `err` is a Riot 404: the player, match or game does not exist.
pub fn is_not_found(err IError) bool {
	if err is RiotError {
		return err.kind == .not_found
	}
	return false
}

// is_rate_limited reports whether `err` is a rate limit: no slot came in time, or Riot said 429.
// Background work backs off on it (#54).
pub fn is_rate_limited(err IError) bool {
	if err is RiotError {
		return err.kind == .rate_limited
	}
	return false
}

// retryable reports whether a call may be tried again: only server errors and network trouble.
pub fn (e RiotError) retryable() bool {
	return e.kind == .unavailable && e.status != 501
}
