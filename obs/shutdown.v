module obs

import os
import sync
import time

struct ShutdownState {
mut:
	mu        &sync.Mutex = sync.new_mutex()
	requested bool
	signal    string
}

const shutdown_state = &ShutdownState{}

fn on_signal(sig os.Signal) {
	mut s := shutdown_state
	s.mu.lock()
	s.requested = true
	s.signal = sig.str()
	s.mu.unlock()
}

// trap_signals makes SIGTERM and SIGINT request a graceful shutdown instead of killing the
// process; `shutdown_requested` and `wait_shutdown` report it.
pub fn trap_signals() {
	os.signal_opt(.term, on_signal) or {}
	os.signal_opt(.int, on_signal) or {}
}

pub fn shutdown_requested() bool {
	mut s := shutdown_state
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	return s.requested
}

// request_shutdown asks for a shutdown from inside the process (tests, fatal errors).
pub fn request_shutdown(reason string) {
	mut s := shutdown_state
	s.mu.lock()
	s.requested = true
	s.signal = reason
	s.mu.unlock()
}

// wait_shutdown blocks until a shutdown is requested and returns its reason.
pub fn wait_shutdown() string {
	for !shutdown_requested() {
		time.sleep(200 * time.millisecond)
	}
	mut s := shutdown_state
	s.mu.lock()
	defer {
		s.mu.unlock()
	}
	return s.signal
}
